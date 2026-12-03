# frozen_string_literal: true

# Karafka should not warn about enqueued jobs when the app routes no active_job_topic at all, as
# then it only produces jobs and other apps run them

setup_karafka
setup_active_job

draw_routes do
  topic DT.topics[0] do
    consumer Class.new(Karafka::BaseConsumer)
  end
end

Karafka::Admin.create_topic(DT.topics[1], 1, 1)

Karafka.monitor.subscribe("active_job.queue.unrouted") do |event|
  DT[:unrouted] << event
end

class Job < ActiveJob::Base
  queue_as DT.topics[1]

  karafka_options(
    dispatch_method: :produce_sync,
    dispatch_many_method: :produce_many_sync
  )

  def perform
  end
end

Job.perform_later
ActiveJob.perform_all_later([Job.new])

assert DT[:unrouted].empty?
assert_equal 2, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
