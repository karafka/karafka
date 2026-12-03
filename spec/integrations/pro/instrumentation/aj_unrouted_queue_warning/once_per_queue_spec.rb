# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# Karafka should warn once per queue when a job is enqueued to a queue that no active_job_topic
# routes, and should keep running jobs of routed queues

setup_karafka
setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
end

# Nothing consumes it, as when the broker auto-creates the topic of an unrouted queue
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

Karafka.monitor.subscribe("active_job.queue.unrouted") do |event|
  DT[:unrouted] << event
end

module LoggedWarnings
  def warn(message = nil, &)
    DT[:warnings] << message
    super
  end
end

Karafka.logger.singleton_class.prepend(LoggedWarnings)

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
assert event[:caller].is_a?(Karafka::Pro::ActiveJob::Dispatcher)
assert_equal 1, DT[:warnings].count { |warning| warning.to_s.include?("queue #{DT.topics[1]},") }
assert_equal 3, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
assert DT[:unrouted_performed].empty?
