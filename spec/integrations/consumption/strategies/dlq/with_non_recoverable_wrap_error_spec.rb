# frozen_string_literal: true

# When `#wrap` keeps raising for the same batch, its message should go to the DLQ after the retries
# and the processing should continue

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end

  def wrap(action)
    if action == :consume && messages.first.offset == 1
      DT[:failed] << attempt

      raise "no producer in the pool"
    end

    yield
  end
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    dead_letter_queue(topic: DT.topics[1], max_retries: 2)
  end

  topic DT.topics[1] do
    active false
  end
end

elements = DT.uuids(3)
produce_many(DT.topics[0], elements)

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].include?(2) || Time.now - started_at > 30
end

assert_equal 3, DT[:failed].size
assert_equal [0, 2], DT[:consumed]
assert_equal [elements[1]], Karafka::Admin.read_topic(DT.topics[1], 0, 10).map(&:raw_payload)
assert_equal 3, fetch_next_offset(DT.topics[0])
