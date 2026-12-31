# frozen_string_literal: true

# A user subscriber that raises on `rebalance.partitions_revoked` must not stop Karafka's own
# revoke handling. `#revoked` must still run for every lost partition and a new consumer instance
# must be used once the partition comes back. The error is still reported once per raise.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoked.error]) do |config|
  config.max_messages = 1_000
end

DT[:revoked] = []
DT[:lost] = []
DT[:regained] = []
DT[:errors] = []
DT[:raises] = []
DT[:attempts] = []
DT[:before] = {}
DT[:after] = {}

# Records the partitions this member is losing, then raises. Subscribed before the client exists,
# so on the buggy path it runs before Karafka's own revoke handling and skips it.
Karafka.monitor.subscribe("rebalance.partitions_revoked") do |event|
  DT[:raises] << true

  event[:tpl].to_h.each_value do |partitions|
    partitions.each { |partition| DT[:lost] << partition.partition }
  end

  raise StandardError, "raising revoked subscriber"
end

# Records partitions that came back after being lost, so we only read the consumer instance as
# "after" once the partition was revoked and assigned again.
Karafka.monitor.subscribe("rebalance.partitions_assigned") do |event|
  event[:tpl].to_h.each_value do |partitions|
    partitions.each do |partition|
      DT[:regained] << partition.partition if DT[:lost].include?(partition.partition)
    end
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:type] if event[:type] == "callbacks.rebalance.partitions_revoked.error"
end

class Consumer < Karafka::BaseConsumer
  def consume
    if DT[:regained].include?(partition)
      DT[:after][partition] ||= object_id
    else
      DT[:before][partition] ||= object_id
    end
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
  # Start only once Karafka consumed from both partitions, so both have a "before" instance
  sleep(0.1) until DT[:before].keys.sort == [0, 1]

  loop do
    break if DT[:after].keys.sort == [0, 1]

    consumer.subscribe(DT.topic)
    consumer.each { break }

    10.times { break if consumer.poll(1_000) }

    consumer.unsubscribe
    consumer.poll(1_000)

    DT[:attempts] << true
  end
end

# Stop on the "after" data for both partitions, never on `#revoked`: on the buggy path `#revoked`
# never runs, so waiting on it would hang instead of failing on the assertions below.
start_karafka_and_wait_until do
  DT[:after].keys.sort == [0, 1]
end

other.join(10) || raise

consumer.close

# The scenario happened: both partitions were lost and then regained
assert_equal([0, 1], DT[:lost].uniq.sort, DT)
assert_equal([0, 1], DT[:regained].uniq.sort, DT)

# Karafka's own revoke handling ran for both partitions
assert_equal([0, 1], DT[:revoked].uniq.sort, DT)

# Both partitions had a consumer before being lost and after coming back
assert_equal([0, 1], DT[:before].keys.sort, DT)
assert_equal([0, 1], DT[:after].keys.sort, DT)

# A new consumer instance handled each partition after it came back
DT[:before].each do |partition, before_id|
  assert_not_equal(before_id, DT[:after][partition])
end

# Each raise was reported exactly once
assert(DT[:raises].size >= 1, DT)
assert_equal(DT[:raises].size, DT[:errors].size)
