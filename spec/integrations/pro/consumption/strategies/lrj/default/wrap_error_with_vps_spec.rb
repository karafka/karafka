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

# When `#wrap` raises for one of the virtual partitions on a Long-Running Jobs topic, the whole batch
# should be retried collapsed, the same way as after an error in `#consume`

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.concurrency = 5
end

MUTEX = Mutex.new

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:collapsed] << collapsed?
    messages.each { |message| DT[:consumed] << message.offset }
  end

  def wrap(action)
    fail_now = action == :consume && MUTEX.synchronize do
      DT[:failed].empty? && DT[:failed] << messages.map(&:offset)
    end

    raise "no producer in the pool" if fail_now

    yield
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    filter FlowStabilizer
    virtual_partitions(partitioner: ->(message) { message.raw_payload })
  end
end

produce_many(DT.topic, Array.new(100) { |i| (i % 5).to_s })

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].uniq.size >= 100 || Time.now - started_at > 30
end

assert DT[:failed].first.size < 100
assert_equal (0..99).to_a, DT[:consumed].uniq.sort
assert DT[:collapsed].include?(true)
assert_equal 100, fetch_next_offset
