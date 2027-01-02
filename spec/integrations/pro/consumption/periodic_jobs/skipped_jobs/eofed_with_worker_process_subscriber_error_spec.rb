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

# When a `worker.process` subscriber raises for an eofed job, `#tick` must keep running on that
# partition. Partition 0 is the clock: we stop once it ticked ten times after the fault

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.kafka[:"enable.partition.eof"] = true
end

class Consumer < Karafka::BaseConsumer
  def tick
    DT[:ticks] << [partition, DT[:failed].any?]
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  job = event[:job]
  next unless job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Eofed)
  next unless job.executor.partition == 1
  next if DT[:failed].any?

  DT[:failed] << true

  raise "subscriber error"
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
    eofed true
    periodic interval: 100
  end
end

start_karafka_and_wait_until do
  DT[:ticks].count { |tick_partition, after_fault| tick_partition == 0 && after_fault } >= 10
end

assert_equal [true], DT[:failed]

p1_ticks = DT[:ticks].count { |tick_partition, after_fault| tick_partition == 1 && after_fault }
assert p1_ticks >= 3
