# frozen_string_literal: true

# When `#wrap` of the ActiveJob consumer raises for `#consume`, the jobs should be retried and not
# skipped

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

setup_active_job

class Consumer < Karafka::ActiveJob::Consumer
  def wrap(action)
    if action == :consume && DT[:failed].size < 2
      DT[:failed] << messages.first.offset

      raise "no producer in the pool"
    end

    yield
  end
end

Karafka::App.config.internal.active_job.consumer_class = Consumer

draw_routes do
  active_job_topic DT.topic
end

class Job < ActiveJob::Base
  queue_as DT.topic

  def perform(value)
    DT[:consumed] << value
  end
end

3.times { |value| Job.perform_later(value) }

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].size >= 3 || Time.now - started_at > 30
end

assert_equal [0, 0], DT[:failed]
assert_equal [0, 1, 2], DT[:consumed]
assert_equal 3, fetch_next_offset
