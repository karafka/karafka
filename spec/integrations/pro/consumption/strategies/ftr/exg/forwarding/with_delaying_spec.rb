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

# When messages are delayed and none of them expired, idle runs should have nothing to forward and
# messages should be consumed after the delay

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

Karafka.monitor.subscribe("filtering.throttled") do
  DT[:delayed] << true
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(600_000, dispatch_to: DT.topics[1])
    delay_by(5_000)
  end

  topic DT.topics[1] do
    active false
  end
end

# Timestamp ahead of the clock, so the messages are always still too young when they are first polled
produce_many(
  DT.topics[0],
  DT.uuids(5),
  timestamp: ((Time.now.utc.to_f * 1_000) + 10_000).to_i
)

start_karafka_and_wait_until do
  DT[:consumed].size >= 5
end

assert !DT[:delayed].empty?
assert_equal (0..4).to_a, DT[:consumed]
assert DT[:forwarded_offsets].empty?
assert_equal 5, fetch_next_offset(DT.topics[0])
