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

# When forwarding fails in the idle job and a delayed message precedes the expired one, the partition
# should go back to the delayed message, so it is not skipped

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

WaterDrop::Producer.prepend(FailingDispatch)

class Consumer < Karafka::BaseConsumer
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
    expire_in(600_000, dispatch_to: DT.topics[1])
    delay_by(5_000)
  end

  topic DT.topics[1] do
    active false
  end
end

now = (Time.now.utc.to_f * 1_000).to_i

# The first poll can return only one message, so the two that matter come after a regular one
produce(DT.topics[0], "regular", timestamp: now - 60_000)
# Ahead of the clock, so the message is still too young when it is first polled
produce(DT.topics[0], "delayed", timestamp: now + 10_000)
produce(DT.topics[0], "expired", timestamp: now - 1_200_000)

start_karafka_and_wait_until do
  DT[:consumed].size >= 2 && DT[:forwarded_offsets].size >= 1
end

assert_equal 1, DT[:failures].size
assert_equal [0, 1], DT[:consumed]
assert_equal [2], DT[:forwarded_offsets]
