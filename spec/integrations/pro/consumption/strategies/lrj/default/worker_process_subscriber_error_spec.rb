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

# When a `worker.process` subscriber raises on a Long-Running Jobs topic, the batch should be retried
# and the partition should not stay paused

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
    DT[:attempts] << attempt
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  job = event[:job]

  next unless job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Consume)
  next unless DT[:failed].size < 2

  DT[:failed] << job.messages.first.offset

  raise "subscriber error"
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error].class
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
  end
end

produce_many(DT.topic, DT.uuids(3))

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].size >= 3 || Time.now - started_at > 30
end

assert_equal [0, 0], DT[:failed]
assert_equal [0, 1, 2], DT[:consumed]
assert_equal [3, 1, 1], DT[:attempts]
assert_equal [RuntimeError] * 2, DT[:errors]
assert_equal 3, fetch_next_offset
