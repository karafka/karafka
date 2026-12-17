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

# With virtual partitions and a DLQ, failed forwarding of expired messages should be retried past
# the DLQ retries and never dispatched to the DLQ nor skipped

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.concurrency = 5
end

module FailingDispatch
  def produce_many_sync(messages)
    if messages.first[:topic] == DT.topics[1] && DT[:failures].size < 3
      DT[:failures] << true
      raise Rdkafka::RdkafkaError.new(3, details: { topic: DT.topics[1] })
    end

    super
  end
end

WaterDrop::Producer.prepend(FailingDispatch)

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:flow] << [:consumed, message.offset] }
  end
end

Karafka.monitor.subscribe("filtering.expired.dispatched") do |event|
  event[:messages].each { |message| DT[:flow] << [:forwarded, message.offset] }
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    expire_in(60_000, dispatch_to: DT.topics[1])
    dead_letter_queue(topic: DT.topics[2], max_retries: 1)
    virtual_partitions(
      partitioner: ->(message) { message.raw_payload }
    )
  end

  topic DT.topics[2] do
    active false
  end

  topic DT.topics[1] do
    active false
  end
end

old_timestamp = ((Time.now.utc.to_f * 1_000) - 600_000).to_i

produce(DT.topics[0], "fresh-0")
produce_many(DT.topics[0], %w[old-1 old-2], timestamp: old_timestamp)
produce(DT.topics[0], "fresh-3")

start_karafka_and_wait_until do
  DT[:flow].include?([:consumed, 3])
end

assert_equal(
  [[:consumed, 0], [:forwarded, 1], [:forwarded, 2], [:consumed, 3]],
  DT[:flow]
)
assert_equal 3, DT[:failures].size
assert(DT[:errors].all?(Karafka::Errors::ExpiredDispatchError))
assert(DT[:errors].all? { |error| error.cause.is_a?(Rdkafka::RdkafkaError) })
assert_equal %w[old-1 old-2], Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:raw_payload)
assert_equal 4, fetch_next_offset(DT.topics[0])
assert_equal [], Karafka::Admin.read_topic(DT.topics[2], 0, 100)
