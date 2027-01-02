# frozen_string_literal: true

# When `#wrap` raises for `#consume` with manual offset management, the batch should be retried and
# the offset should move only with the user marking

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }

    mark_as_consumed!(messages.last) if messages.last.offset < 2
  end

  def wrap(action)
    if action == :consume && messages.first.offset == 1 && DT[:failed].size < 2
      DT[:failed] << messages.first.offset

      raise "no producer in the pool"
    end

    yield
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    manual_offset_management true
  end
end

produce_many(DT.topic, DT.uuids(3))

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].size >= 3 || Time.now - started_at > 30
end

assert_equal [1, 1], DT[:failed]
assert_equal [0, 1, 2], DT[:consumed]
assert_equal 2, fetch_next_offset
