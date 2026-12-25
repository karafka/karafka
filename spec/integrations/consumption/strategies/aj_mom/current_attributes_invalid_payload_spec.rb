# frozen_string_literal: true

# When a job payload carries a CurrentAttributes attribute that is not a Hash, loading it raises
# Karafka::Errors::InvalidArgumentError (reported on error.occurred) and the job does not run.

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.concurrency = 1
end

setup_active_job

require "karafka/active_job/current_attributes"

draw_routes do
  active_job_topic DT.topic
end

class Current < ActiveSupport::CurrentAttributes
  attribute :tenant
end

Karafka::ActiveJob::CurrentAttributes.persist(Current)

class InvalidCattrJob < ActiveJob::Base
  queue_as DT.topic

  def perform
    DT[:ran] << true
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

payload = InvalidCattrJob.new.serialize.merge("cattr_0" => [["tenant", "t"]])

Karafka.producer.produce_sync(topic: DT.topic, payload: payload.to_json)

start_karafka_and_wait_until do
  DT[:errors].any?
end

error = DT[:errors].first

assert error.is_a?(Karafka::Errors::InvalidArgumentError)
assert error.is_a?(Karafka::Errors::InvalidConfigurationError)
assert DT[:ran].empty?
