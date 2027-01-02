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

# With virtual partitions some of the `#eofed` may end before a stop request and some after it. The
# last one should not resume the partition, as the listener may still be in its last poll and would
# start a new `#consume`

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 10
  # Long enough, so the poll is still active when the last `#eofed` ends after the stop request
  config.max_wait_time = 4_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:offsets] << message.offset }
  end

  def eofed
    first = synchronize do
      DT[:started] << object_id
      DT[:started].size == 1
    end

    if first
      produce_sync(topic: topic.name, payload: "1")
      DT[:produced] << true
    else
      sleep(0.05) until Karafka::App.stopping?
      DT[:ended_after_stop] << true
    end
  end
end

draw_routes do
  topic(DT.topic) do
    consumer Consumer
    long_running_job true
    eofed true
    virtual_partitions(
      partitioner: lambda(&:raw_payload)
    )
  end
end

produce_many(DT.topic, DT.uuids(50))

start_karafka_and_wait_until do
  DT.key?(:produced) && DT[:started].size >= 3
end

assert DT[:ended_after_stop].size >= 2
assert_equal (0..49).to_a, DT[:offsets].sort
assert_equal 50, fetch_next_offset
