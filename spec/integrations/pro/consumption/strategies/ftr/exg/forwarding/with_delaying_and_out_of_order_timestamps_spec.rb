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

# When all messages of a batch are either expired or delayed, expired messages placed after a delayed
# one should be forwarded without committing past the delayed one

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << true
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

Karafka.monitor.subscribe("filtering.throttled") do |event|
  DT[:paused_offsets] << event[:message].offset
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(60_000, dispatch_to: DT.topics[1])
    delay_by(50_000)
  end

  topic DT.topics[1] do
    active false
  end
end

now = (Time.now.utc.to_f * 1_000).to_i
old = now - 600_000

[old, old, now, old].each { |timestamp| produce(DT.topics[0], "1", timestamp: timestamp) }

start_karafka_and_wait_until do
  DT[:forwarded_offsets].size >= 3 && DT[:paused_offsets].size >= 1
end

assert_equal [0, 1, 3], DT[:forwarded_offsets]
assert_equal [2], DT[:paused_offsets].uniq
assert DT[:consumed].empty?
assert_equal 2, fetch_next_offset(DT.topics[0])
