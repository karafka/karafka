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

# When quiet is requested while `#eofed` runs on an LRJ topic, the end of `#eofed` should not resume
# the partition. The listener may still be in its last poll and would start a new `#consume`

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 5
  # Long enough, so the poll is still active when `#eofed` ends after the quiet request
  config.max_wait_time = 4_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:offsets] << messages.first.offset
  end

  def eofed
    return if DT.key?(:eofed)

    DT[:eofed] << true
    produce_sync(topic: topic.name, payload: "1")
    DT[:produced] << true
    sleep(0.05) until Karafka::App.done?
    DT[:done_state] << Karafka::App.quieting?
  end

  def shutdown
    DT[:shutdown] << true
  end
end

draw_routes do
  topic(DT.topic) do
    consumer Consumer
    long_running_job true
    eofed true
  end
end

produce(DT.topic, "1")

signals = Thread.new do
  sleep(0.1) until DT.key?(:produced)
  Process.kill("TSTP", Process.pid)

  # Runs only once all the listeners are quiet
  sleep(0.1) until DT.key?(:shutdown)
  Process.kill("QUIT", Process.pid)
end

start_karafka_and_wait_until { false }

signals.join

assert_equal [true], DT[:done_state]
assert_equal [0], DT[:offsets]
assert_equal 1, fetch_next_offset
