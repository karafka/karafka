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

# The partition of an LRJ topic should be resumed right after `#eofed` and not only after the
# current poll ends, as otherwise new data would wait for the rest of `max_wait_time`.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.max_wait_time = 10_000
end

class Consumer < Karafka::BaseConsumer
  def consume
  end

  def eofed
    # Make sure, that the listener already polls when we finish
    sleep(1)
    DT[:events] << :eofed
  end
end

Karafka.monitor.subscribe("client.resume") do |_|
  DT[:events] << :resume unless DT[:events].empty?
end

Karafka.monitor.subscribe("connection.listener.fetch_loop") do |_|
  DT[:events] << :fetch_loop unless DT[:events].empty?
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    eofed true
  end
end

produce(DT.topic, "1")

start_karafka_and_wait_until do
  DT[:events].include?(:resume)
end

assert_equal %i[eofed resume], DT[:events].first(2)
