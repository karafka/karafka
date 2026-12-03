# frozen_string_literal: true

# Karafka should not warn about jobs enqueued to unrouted queues when the warning is turned off,
# for example because other apps with other routes consume those queues

setup_karafka do |config|
  config.internal.active_job.unrouted_queues_warning.active = false
end

setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
end

Karafka::Admin.create_topic(DT.topics[1], 1, 1)

Karafka.monitor.subscribe("active_job.queue.unrouted") do |event|
  DT[:unrouted] << event
end

class RoutedJob < ActiveJob::Base
  queue_as DT.topics[0]

  def perform
    DT[:performed] << true
  end
end

class UnroutedJob < ActiveJob::Base
  queue_as DT.topics[1]

  def perform
  end
end

UnroutedJob.perform_later
RoutedJob.perform_later

start_karafka_and_wait_until do
  DT[:performed].size >= 1
end

assert DT[:unrouted].empty?
