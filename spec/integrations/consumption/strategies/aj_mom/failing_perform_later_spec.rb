# frozen_string_literal: true

# OSS Karafka should raise `ProFeatureRequiredError` naming Karafka Pro on a future `#enqueue_at`
# outside of a consumer

setup_karafka(allow_errors: true)
setup_active_job

draw_routes do
  active_job_topic DT.topic
end

class Job < ActiveJob::Base
  queue_as DT.topic

  def perform
  end
end

failed = false

begin
  Job.set(wait: 1.week).perform_later
rescue Karafka::Errors::ProFeatureRequiredError => e
  failed = e.message.include?("requires Karafka Pro")
end

assert failed
