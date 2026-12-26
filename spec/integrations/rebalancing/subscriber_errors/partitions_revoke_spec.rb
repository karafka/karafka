# frozen_string_literal: true

# A user subscriber that raises on the `rebalance.partitions_revoke` pre-event must not stop
# Karafka's revoke handling: `#revoked` still runs for every lost partition and the partitions are
# consumed again once they come back. The error is still reported once per raise.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoke.error]) do |config|
  config.max_messages = 1_000
end

DT[:seen] = Set.new
DT[:revoked] = []
DT[:reclaimed] = []
DT[:errors] = []
DT[:raises] = []
DT[:attempts] = []

# Raises on the pre-revoke event. Subscribed before the client exists.
Karafka.monitor.subscribe("rebalance.partitions_revoke") do
  DT[:raises] << true
  raise StandardError, "raising revoke subscriber"
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:type] if event[:type] == "callbacks.rebalance.partitions_revoke.error"
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:seen] << partition
    # Only a consume after a revoke proves Karafka got the partition back
    DT[:reclaimed] << partition if DT[:revoked].include?(partition)
  end

  def revoked
    DT[:revoked] << partition
  end
end

draw_topics do
  topic DT.topics[0] do
    partitions 2
  end
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
  end
end

Thread.new do
  loop do
    produce(DT.topic, "x", partition: 0)
    produce(DT.topic, "x", partition: 1)
    sleep(0.05)
  rescue WaterDrop::Errors::ProducerClosedError, Rdkafka::ClosedProducerError
    break
  end
end

consumer = setup_rdkafka_consumer

other = Thread.new do
  # Start only once Karafka consumed from both partitions
  sleep(0.1) until DT[:seen].size >= 2

  loop do
    consumer.subscribe(DT.topic)
    consumer.each { break }

    10.times { break if consumer.poll(1_000) }

    consumer.unsubscribe
    consumer.poll(1_000)

    DT[:attempts] << true

    break if DT[:attempts].size >= 4
  end
end

start_karafka_and_wait_until do
  DT[:attempts].size >= 4 && !DT[:revoked].empty? &&
    DT[:revoked].uniq.all? { |partition| DT[:reclaimed].include?(partition) }
end

other.join(10) || raise

consumer.close

# `#revoked` ran for both partitions despite the raising pre-revoke subscriber
assert_equal([0, 1], DT[:revoked].uniq.sort, DT)

# Both partitions were consumed again after they came back
assert_equal([0, 1], DT[:reclaimed].uniq.sort, DT)

# The pre-revoke event fired and was contained
assert(DT[:raises].size >= 1, DT)
assert_equal(DT[:raises].size, DT[:errors].size)
