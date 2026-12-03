# frozen_string_literal: true

# Karafka should warn once per queue when a job is enqueued to a queue that no active_job_topic
# routes, and should keep running jobs of routed queues

strio = StringIO.new

setup_karafka do |config|
  config.logger = Logger.new(strio)
end

setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
end

# Nothing consumes it, as when the broker auto-creates the topic of an unrouted queue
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
    DT[:unrouted_performed] << true
  end
end

2.times { UnroutedJob.perform_later }
ActiveJob.perform_all_later([UnroutedJob.new, RoutedJob.new])
RoutedJob.perform_later

start_karafka_and_wait_until do
  DT[:performed].size >= 2
end

assert_equal 1, DT[:unrouted].size

event = DT[:unrouted].first

assert_equal DT.topics[1], event[:queue_name]
assert event[:job].is_a?(UnroutedJob)
assert event[:caller].is_a?(Karafka::ActiveJob::Dispatcher)
assert_equal 1, strio.string.scan("enqueued to queue #{DT.topics[1]},").size
assert_equal 3, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
assert DT[:unrouted_performed].empty?
