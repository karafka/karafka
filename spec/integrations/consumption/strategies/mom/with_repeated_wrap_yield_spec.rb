# frozen_string_literal: true

# When `#wrap` raises after the `yield`, rescues it and yields again, the batch should not be consumed
# for the second time

setup_karafka do |config|
  config.max_messages = 1
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }

    mark_as_consumed!(messages.last) if messages.last.offset < 2
  end

  def wrap(action)
    return yield unless action == :consume

    begin
      yield

      raise "producer return failed"
    rescue
      yield
    end
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    manual_offset_management true
  end
end

produce_many(DT.topic, DT.uuids(4))

start_karafka_and_wait_until do
  DT[:consumed].include?(3)
end

assert_equal [0, 1, 2, 3], DT[:consumed]
assert_equal 2, fetch_next_offset
