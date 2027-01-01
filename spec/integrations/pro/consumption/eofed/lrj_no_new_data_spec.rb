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

# librdkafka reports eof again after each resume. On LRJ topics the partition is paused for the
# time `#eofed` runs, but `#eofed` should still run only once when there is no new data.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:events] << message.offset }
  end

  def eofed
    DT[:events] << :eofed
  end
end

Karafka.monitor.subscribe("client.resume") do |_|
  DT[:resumed] << Time.now.to_f if DT[:events].last == :eofed
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    eofed true
  end
end

produce_many(DT.topic, DT.uuids(1))

start_karafka_and_wait_until do
  # The next eof should work as usual after the repeated one was skipped
  if DT[:resumed].size == 1 && DT[:produced].empty? && Time.now.to_f - DT[:resumed].first > 5
    DT[:produced] << true
    produce(DT.topic, "1")
  end

  DT[:events].size >= 4
end

assert_equal [0, :eofed, 1, :eofed], DT[:events]
