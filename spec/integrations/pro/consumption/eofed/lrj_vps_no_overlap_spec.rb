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

# With virtual partitions each of them runs its own `#eofed`. The partition should be resumed only
# after the last of them is done, also when they take different time.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 10
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << monotonic_now

    messages.each { |message| DT[:offsets] << message.offset }
  end

  def eofed
    started_at = monotonic_now
    DT[:started] << object_id
    sleep(1 + (DT[:started].size % 4))
    DT[:eofed] << [object_id, started_at, monotonic_now]
  end

  private

  def monotonic_now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    manual_offset_management true
    eofed true
    virtual_partitions(
      partitioner: lambda(&:raw_payload)
    )
  end
end

produce_many(DT.topic, DT.uuids(50))

producer = Thread.new do
  sleep(0.1) until DT[:started].size >= 3

  produce_many(DT.topic, DT.uuids(50))
end

start_karafka_and_wait_until do
  DT[:offsets].size >= 100
end

producer.join

consumed_during_eofed = DT[:consumed].count do |at|
  DT[:eofed].any? { |_, from, to| at > from && at < to }
end

assert DT[:started].uniq.size >= 3
assert_equal 0, consumed_during_eofed
assert_equal (0..99).to_a, DT[:offsets].sort
