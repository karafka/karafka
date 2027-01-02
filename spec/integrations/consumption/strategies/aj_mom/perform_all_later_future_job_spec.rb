# frozen_string_literal: true

# OSS Karafka should raise `ProFeatureRequiredError` naming Karafka Pro on a `perform_all_later`
# batch with a future job, without dispatching any job of that batch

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
  ActiveJob.perform_all_later(Job.new, Job.new.set(wait: 1.week))
rescue Karafka::Errors::ProFeatureRequiredError => e
  failed = e.message.include?("requires Karafka Pro")
end

assert failed
assert_equal [], Karafka::Admin.read_topic(DT.topic, 0, 10) || []
