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

# When forwarding of a fully expired batch fails in the idle job, it should be reported, the
# partition should go back to the first expired message and a retry should forward them

setup_karafka(allow_errors: %w[consumer.expired.dispatch.error])

module FailingDispatch
  def produce_many_sync(messages)
    if messages.first[:topic] == DT.topics[1] && DT[:failures].empty?
      DT[:failures] << true
      raise Rdkafka::RdkafkaError.new(3, details: { topic: DT.topics[1] })
    end

    super
  end
end

Karafka.producer.singleton_class.prepend(FailingDispatch)

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << true
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  DT[:forwarded_offsets].concat(event[:messages].map(&:offset))
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << [event[:type], event[:error].class]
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

produce_many(DT.topics[0], DT.uuids(5), timestamp: old_timestamp)

start_karafka_and_wait_until do
  DT[:forwarded_offsets].size >= 5
end

assert_equal [["consumer.expired.dispatch.error", Karafka::Errors::ExpiredDispatchError]], DT[:errors]
assert_equal (0..4).to_a, DT[:forwarded_offsets].sort
assert DT[:consumed].empty?
assert_equal 5, Karafka::Admin.read_topic(DT.topics[1], 0, 100).size
assert_equal 5, fetch_next_offset(DT.topics[0])
