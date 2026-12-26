# frozen_string_literal: true

# A user subscriber that raises on the `rebalance.partitions_assign` pre-event must not stop the
# assignment: librdkafka still assigns the partitions and their messages are consumed. The error
# is still reported once per raise.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_assign.error]) do |config|
  config.max_messages = 100
end

DT[:consumed] = Set.new
DT[:errors] = []
DT[:raises] = []

# Raises on the pre-assign event. Subscribed before the client exists.
Karafka.monitor.subscribe("rebalance.partitions_assign") do
  DT[:raises] << true
  raise StandardError, "raising assign subscriber"
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:type] if event[:type] == "callbacks.rebalance.partitions_assign.error"
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << [message.partition, message.offset] }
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

produce_many(DT.topic, DT.uuids(50), partition: 0)
produce_many(DT.topic, DT.uuids(50), partition: 1)

start_karafka_and_wait_until do
  DT[:consumed].size >= 100
end

# The pre-assign event fired and was contained
assert(DT[:raises].size >= 1, DT)
assert_equal(DT[:raises].size, DT[:errors].size)

# Both partitions were assigned and their messages consumed despite the raising subscriber
assert_equal([0, 1], DT[:consumed].map(&:first).uniq.sort, DT)
