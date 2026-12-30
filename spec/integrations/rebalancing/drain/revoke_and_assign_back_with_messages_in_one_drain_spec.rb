# frozen_string_literal: true

# When an eager rebalance revokes partitions, assigns them back and librdkafka fetches their
# messages again, all inside one drain call, the drain returns messages from after the
# re-assignment. Karafka removes them together with the ones from before the revocation, so it has
# to seek back to them. Without that seek they would be skipped.
#
# Another member joins and leaves while slow rebalance subscribers keep the drain call busy, so two
# rebalances are served in one drain.

PARTITIONS = 2
PREFETCHED = 3_000
PRODUCED_LATER = 1_200

setup_karafka do |config|
  config.concurrency = 2
  config.max_messages = 5_000
  config.kafka[:"max.partition.fetch.bytes"] = 4_096
  config.kafka[:"heartbeat.interval.ms"] = 500
  config.kafka[:"partition.assignment.strategy"] = "range"
end

track_drain_seek_plans

module RebalancesInOneDrain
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
    DT.data.delete(:in_drain)
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(RebalancesInOneDrain)

Karafka.monitor.subscribe("rebalance.partitions_revoked") do
  next unless DT.key?(:in_drain)

  DT[:revocations] << true
  # The other member leaves and we rejoin meanwhile
  sleep(6)
end

Karafka.monitor.subscribe("rebalance.partitions_assigned") do
  next unless DT.key?(:in_drain)

  DT[:assignments] << true
  # librdkafka fetches messages of the new assignment meanwhile
  sleep(3)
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
  topic DT.topic do
    partitions PARTITIONS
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

# Without two rebalances and a planned seek back, this spec would not test anything
assert DT[:revocations].size >= 2, DT[:revocations]
assert DT[:assignments].size >= 2, DT[:assignments]
assert !DT[:drain_rewinds].empty?

PARTITIONS.times { |partition| assert_equal expected, DT[partition].uniq.sort }
