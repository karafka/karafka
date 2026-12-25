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

# When the user `#wrap` holds the consumer shared lock around the whole job, expired messages should
# still be forwarded and nothing should reach the DLQ

setup_karafka do |config|
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def wrap(action, &block)
    (action == :consume) ? synchronize(&block) : yield
  end

  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(60_000, dispatch_to: DT.topics[1])
    virtual_partitions(
      partitioner: ->(message) { message.raw_payload }
    )
    dead_letter_queue(topic: DT.topics[2], max_retries: 1)
  end

  topic DT.topics[1] do
    active false
  end

  topic DT.topics[2] do
    active false
  end
end

old_timestamp = ((Time.now.utc.to_f * 1_000) - 600_000).to_i

produce_many(DT.topics[0], DT.uuids(2))
produce_many(DT.topics[0], DT.uuids(3), timestamp: old_timestamp)
produce_many(DT.topics[0], DT.uuids(3))

start_karafka_and_wait_until do
  DT[:consumed].uniq.size >= 5
end

assert_equal [2, 3, 4], DT[:forwarded_offsets]
assert_equal [0, 1, 5, 6, 7], DT[:consumed].sort
assert_equal 3, Karafka::Admin.read_topic(DT.topics[1], 0, 100).size
assert Karafka::Admin.read_topic(DT.topics[2], 0, 100).empty?
assert_equal 8, fetch_next_offset(DT.topics[0])
