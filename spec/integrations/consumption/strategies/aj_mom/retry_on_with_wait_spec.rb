# frozen_string_literal: true

# In OSS, a Rails `retry_on` with a wait (the default) cannot schedule the retry. Karafka should
# raise `ProFeatureRequiredError` naming Karafka Pro and the job's own error, keep the job's error
# as the cause and retry the job with its pause and backoff

setup_karafka(allow_errors: %w[consumer.consume.error])

setup_active_job

draw_routes do
  active_job_topic DT.topic
end

DeadlockError = Class.new(StandardError)

class DeadlockedJob < ActiveJob::Base
  queue_as DT.topic

  retry_on DeadlockError, attempts: 2

  def perform
    DT[:executions] << executions

    raise DeadlockError
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

DeadlockedJob.perform_later

start_karafka_and_wait_until do
  DT[:executions].size >= 4
end

assert_equal [1], DT[:executions].uniq
assert(DT[:errors].size >= 3)
assert_equal [Karafka::Errors::ProFeatureRequiredError], DT[:errors].map(&:class).uniq
assert DT[:errors].all? { |error| error.message.include?("requires Karafka Pro") }
assert DT[:errors].all? { |error| error.message.include?("after: DeadlockError") }
assert_equal [DeadlockError], DT[:errors].map { |error| error.cause.class }.uniq
