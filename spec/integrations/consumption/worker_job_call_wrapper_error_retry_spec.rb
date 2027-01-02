# frozen_string_literal: true

# When the Rails executor (or any `worker_job_call_wrapper`) raises before `#consume`, the batch
# should be retried and not skipped

class Wrapper
  def wrap
    if DT[:failed].size < 2
      DT[:failed] << true

      raise "to_run error"
    end

    yield
  end
end

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
  config.internal.processing.worker_job_call_wrapper = Wrapper.new
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
    DT[:attempts] << attempt
  end
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(3))

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].size >= 3 || Time.now - started_at > 30
end

assert_equal [true, true], DT[:failed]
assert_equal [0, 1, 2], DT[:consumed]
assert_equal [3, 1, 1], DT[:attempts]
assert_equal 3, fetch_next_offset
