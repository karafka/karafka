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

# When all messages of a batch expire with manual offset management, they should be forwarded in
# the idle job and no offset should be marked, as the user owns the offsets

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << true
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(60_000, dispatch_to: DT.topics[1])
    manual_offset_management(true)
  end

  topic DT.topics[1] do
    active false
  end
end

old_timestamp = ((Time.now.utc.to_f * 1_000) - 600_000).to_i

produce_many(DT.topics[0], DT.uuids(10), timestamp: old_timestamp)

start_karafka_and_wait_until do
  DT[:forwarded_offsets].size >= 10
end

assert_equal (0..9).to_a, DT[:forwarded_offsets]
assert DT[:consumed].empty?
assert_equal 10, Karafka::Admin.read_topic(DT.topics[1], 0, 100).size
assert_equal 0, fetch_next_offset(DT.topics[0])
