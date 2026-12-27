# frozen_string_literal: true

# When one drain call serves a revocation of a caught-up partition, its assignment back and its new
# eof, `#eofed` should still run for it. librdkafka reports an eof once, so without new messages
# there would be no other one.

PARTITIONS = 2

setup_karafka do |config|
  config.concurrency = 2
  config.kafka[:"enable.partition.eof"] = true
  config.kafka[:"heartbeat.interval.ms"] = 500
  config.kafka[:"partition.assignment.strategy"] = "range"
end

module RebalanceAndEofInOneDrain
  private

  def drain(room, time_poll)
    return super if !DT.key?(:primed) || DT.key?(:member)

    DT[:member] = Thread.new do
      consumer = setup_rdkafka_consumer(
        "heartbeat.interval.ms": 500,
        "partition.assignment.strategy": "range"
      )
      consumer.subscribe(DT.topic)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
      consumer.poll(50) while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      consumer.close
    end

    # Lets the revocation queue up, so the drain and not the blocking poll serves it
    sleep(1.5)

    DT[:in_drain] = true
    super
  ensure
    DT[:drained] = true if DT.data.delete(:in_drain)
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(RebalanceAndEofInOneDrain)

Karafka.monitor.subscribe("rebalance.partitions_revoked") do
  next unless DT.key?(:in_drain)

  DT[:revoked_in_drain] = true
  # The other member leaves and we rejoin meanwhile
  sleep(6)
end

Karafka.monitor.subscribe("rebalance.partitions_assigned") do |event|
  next unless DT.key?(:in_drain)

  DT[:assigned_in_drain] << event[:tpl].to_h.values.flatten.map(&:partition)
  # librdkafka reaches the eof under the new assignment meanwhile
  sleep(3)
end

class Consumer < Karafka::BaseConsumer
  def consume
    mark_as_consumed!(messages.last)
    DT[:eofed] << [partition, DT.key?(:drained)] if eofed?
  end

  def eofed
    DT[:eofed] << [partition, DT.key?(:drained)]
    DT[:primed] = true if partition.zero?
  end
end

draw_topics do
  topic DT.topic do
    partitions PARTITIONS
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
    eofed true
  end
end

# Partition 0 gets no messages at all, so the eof is all there is
trickle = Thread.new do
  until DT.key?(:finished)
    produce(DT.topic, "1", partition: 1)
    sleep(0.05)
  end
end

deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60

start_karafka_and_wait_until do
  next false unless DT[:eofed].include?([0, true]) ||
    Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

  DT[:finished] = true
  trickle.join
  true
end

# Without a revocation and an assignment back in one drain, this spec would not test anything
assert DT.key?(:revoked_in_drain)
assert_equal [0, 1], DT[:assigned_in_drain].last.sort

assert DT[:eofed].include?([0, true])
