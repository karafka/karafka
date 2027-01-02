# frozen_string_literal: true

# When a `consumer.wrap` subscriber raises for `#consume`, the batch should be retried and not
# skipped

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
    DT[:attempts] << attempt
  end
end

Karafka.monitor.subscribe("consumer.wrap") do |event|
  messages = event[:caller].messages

  next if messages.empty?
  next unless DT[:failed].size < 2

  DT[:failed] << messages.first.offset

  raise "subscriber error"
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(3))

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].size >= 3 || Time.now - started_at > 30
end

assert_equal [0, 0], DT[:failed]
assert_equal [0, 1, 2], DT[:consumed]
assert_equal [3, 1, 1], DT[:attempts]
assert_equal 3, fetch_next_offset
