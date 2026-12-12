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

# With `dispatch_to`, expired messages should be forwarded once to the target topic with their
# key, payload and headers plus the source headers, while fresh messages are consumed

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:dispatched] << event[:dispatch_to]
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(60_000, dispatch_to: DT.topics[1])
  end

  topic DT.topics[1] do
    active false
  end
end

old_timestamp = ((Time.now.utc.to_f * 1_000) - 600_000).to_i

3.times do |i|
  produce(
    DT.topics[0],
    "old-#{i}",
    key: "key-#{i}",
    headers: { "custom" => i.to_s },
    timestamp: old_timestamp + i
  )
end

produce_many(DT.topics[0], %w[fresh-0 fresh-1])

start_karafka_and_wait_until do
  DT[:consumed].size >= 2
end

forwarded = Karafka::Admin.read_topic(DT.topics[1], 0, 100)

assert_equal [3, 4], DT[:consumed]
assert_equal [0, 1, 2], DT[:forwarded_offsets]
assert_equal [DT.topics[1]], DT[:dispatched].uniq
assert_equal %w[old-0 old-1 old-2], forwarded.map(&:raw_payload)
assert_equal %w[key-0 key-1 key-2], forwarded.map(&:raw_key)

forwarded.each_with_index do |message, i|
  assert_equal(
    {
      "custom" => i.to_s,
      "source_topic" => DT.topics[0],
      "source_partition" => "0",
      "source_offset" => i.to_s,
      "source_consumer_group" => Karafka::App.routes.first.id,
      "source_timestamp" => (old_timestamp + i).to_s
    },
    message.raw_headers
  )
end

assert_equal 5, fetch_next_offset(DT.topics[0])
