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

# When user pauses in `#eofed` of an LRJ topic for less than it runs, `#consume` can start next to it.
# The end of `#eofed` should not resume the partition that this `#consume` paused.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:started] << messages.first.offset
    # Still runs when `#eofed` ends
    sleep(8) if DT[:started].size == 2
    DT[:finished] << messages.first.offset
  end

  def eofed
    return if DT[:eofed].any?

    DT[:eofed] << true
    pause(:consecutive, 500)
    sleep(5)
    DT[:eofed_during_consume] << (DT[:started].size > DT[:finished].size)
    DT[:eofed_done] << true
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    eofed true
  end
end

produce(DT.topic, "1")

producer = Thread.new do
  sleep(0.1) while DT[:eofed].empty?
  produce(DT.topic, "1")
  sleep(0.1) while DT[:eofed_done].empty?

  # Without the pause of the running `#consume` they would start another one next to it
  produce(DT.topic, "1")
end

start_karafka_and_wait_until do
  DT[:finished].size >= 3
end

producer.join

assert_equal [true], DT[:eofed_during_consume]
assert_equal [0, 1, 2], DT[:started]
assert_equal [0, 1, 2], DT[:finished]
