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

# Karafka should emit `consumer.revoke` exactly once before `consumer.revoked` when an ActiveJob
# long running job consumer using virtual partitions loses its partition, both with the consumer
# instance as the caller

setup_karafka do |config|
  config.concurrency = 2
  config.max_messages = 1
  config.shutdown_timeout = 60_000
end

setup_active_job

class Job < ActiveJob::Base
  queue_as DT.topic

  karafka_options(
    dispatch_method: :produce_sync
  )

  # Long enough for a second consumer to join and revoke this partition mid-job
  def perform(*)
    DT[:started] = true
    sleep(5)
  end
end

%w[consumer.revoke consumer.revoked].each do |event_id|
  Karafka.monitor.subscribe(event_id) do |event|
    DT[:events] << [event_id, event[:caller]]
  end
end

draw_routes do
  active_job_topic DT.topic do
    long_running_job true
    virtual_partitions(
      partitioner: ->(_) { rand }
    )
  end
end

Job.perform_later(1)

other = Thread.new do
  sleep(0.1) until DT.key?(:started)

  consumer = setup_rdkafka_consumer
  consumer.subscribe(DT.topic)
  consumer.poll(100) until DT.key?(:end)
  consumer.close
end

start_karafka_and_wait_until do
  DT[:events].map(&:first).include?("consumer.revoked")
end

DT[:end] = true
other.join

callers = DT[:events].group_by(&:last)

assert_equal 1, callers.size

callers.each do |caller, events|
  assert caller.is_a?(Karafka::Pro::ActiveJob::Consumer)
  assert_equal %w[consumer.revoke consumer.revoked], events.map(&:first)
end
