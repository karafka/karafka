# frozen_string_literal: true

# When the batch that gets the assignment ends before any message arrives, the next batch should
# end on its first message, even when more messages are already fetched. The batches after it
# should take the already fetched messages in one go.

MESSAGES = 50

setup_karafka do |config|
  config.max_messages = 1_000
  config.max_wait_time = 5_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:sizes] << messages.size
    messages.each { |message| DT[:offsets] << message.offset }
  end
end

draw_routes(Consumer)

track_drains

Karafka.monitor.subscribe("rebalance.partitions_assigned") { DT[:assigned] = true }

Karafka.monitor.subscribe("connection.listener.fetch_loop.received") do |event|
  next unless DT.key?(:assigned)
  next if DT.key?(:produced)
  next unless event[:messages_buffer].empty?

  DT[:produced] = true
  produce_many(DT.topic, DT.uuids(MESSAGES))
end

start_karafka_and_wait_until do
  DT[:offsets].size >= MESSAGES
end

assert_equal (0...MESSAGES).to_a, DT[:offsets]
assert_equal 1, DT[:sizes].first
assert DT[:sizes].max > 1, DT[:sizes]
assert DT[:drains].any?(&:positive?), DT[:drains]
