# frozen_string_literal: true

# With incremental rebalances an assign lists only the new partitions and is often empty. When one
# drain call serves a revocation, an assignment back and then one more assign without the partition,
# messages fetched after the assignment back should not be skipped.
#
# Another member takes a partition and leaves. Then a member of another topic joins, which gives us
# an empty assign. Slow rebalance subscribers keep the drain call busy meanwhile.

PARTITIONS = 2
PREFETCHED = 3_000
PRODUCED_LATER = 1_200

setup_karafka do |config|
  config.concurrency = 2
  config.max_messages = 5_000
  config.kafka[:"max.partition.fetch.bytes"] = 4_096
  config.kafka[:"heartbeat.interval.ms"] = 500
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
end

track_drain_seek_plans

def join_for(topic, seconds)
  consumer = setup_rdkafka_consumer(
    "heartbeat.interval.ms": 500,
    "partition.assignment.strategy": "cooperative-sticky"
  )
  consumer.subscribe(topic)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
  consumer.poll(50) while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
  consumer.close
end

module RebalancesInOneDrain
  private

  def drain(room, time_poll)
    return super if !DT.key?(:primed) || DT.key?(:member)

    DT[:member] = Thread.new do
      # Long enough to take the partition over, as the revocation is served slowly
      join_for(DT.topics[0], 6.5)
      sleep(0.1) until DT[:assignments].any? { |partitions| !partitions.empty? }
      join_for(DT.topics[1], 8)
    end

    # Lets the revocation queue up, so the drain and not the blocking poll serves it
    sleep(1.5)

    DT[:in_drain] = true
    super
  ensure
    DT.data.delete(:in_drain)
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(RebalancesInOneDrain)

Karafka.monitor.subscribe("rebalance.partitions_revoked") do
  next unless DT.key?(:in_drain)

  DT[:revocations] << true
  sleep(4)
end

Karafka.monitor.subscribe("rebalance.partitions_assigned") do |event|
  next unless DT.key?(:in_drain)

  DT[:assignments] << event[:tpl].to_h.values.flatten.map(&:partition)
  # librdkafka fetches messages of the new assignment and the next rebalance starts meanwhile
  sleep(4)
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[partition].concat(messages.map(&:offset))
    DT[:batches] << true
    DT[:primed] = true if DT[:batches].size >= 3

    # Lets librdkafka prefetch
    sleep(0.2)
  end
end

draw_topics do
  topic DT.topics[0] do
    partitions PARTITIONS
  end

  topic DT.topics[1] do
    partitions 1
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
  end
end

PARTITIONS.times { |partition| produce_many(DT.topic, DT.uuids(PREFETCHED), partition: partition) }

# Keeps messages coming, so a blocking poll returns one and a drain follows it
producer = Thread.new do
  sleep(0.1) until DT.key?(:primed)

  (PRODUCED_LATER / 20).times do
    PARTITIONS.times { |partition| produce_many(DT.topic, DT.uuids(20), partition: partition) }
    sleep(0.1)
  end
end

expected = (0...(PREFETCHED + PRODUCED_LATER)).to_a
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120

start_karafka_and_wait_until do
  next true if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

  DT.key?(:member) && !DT[:member].alive? && !producer.alive? &&
    PARTITIONS.times.all? { |partition| DT[partition].last == expected.last }
end

# Without a non-empty assign followed by another one, this spec would not test anything
assert !DT[:revocations].empty?
assigned_back = DT[:assignments].index { |partitions| !partitions.empty? }
assert !assigned_back.nil?, DT[:assignments]
assert_equal [], DT[:assignments].last
assert DT[:assignments].size > assigned_back + 1, DT[:assignments]

PARTITIONS.times { |partition| assert_equal expected, DT[partition].uniq.sort }
