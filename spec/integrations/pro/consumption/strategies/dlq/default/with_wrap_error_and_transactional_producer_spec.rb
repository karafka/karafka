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

# When `#wrap` fails to provide a transactional producer, the DLQ dispatch and the offset should go
# in a transaction of the default transactional producer of the consumer

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
  config.kafka[:"transactional.id"] = SecureRandom.uuid
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end

  def wrap(action)
    if action == :consume && messages.first.offset == 1
      DT[:failed] << attempt

      raise "no producer in the pool"
    end

    yield
  end
end

Karafka.monitor.subscribe("dead_letter_queue.dispatched") do |event|
  DT[:in_transaction] << event[:caller].producer.transaction?
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    dead_letter_queue(topic: DT.topics[1], max_retries: 1)
  end

  topic DT.topics[1] do
    active false
  end
end

elements = DT.uuids(3)
produce_many(DT.topics[0], elements)

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].include?(2) || Time.now - started_at > 30
end

assert_equal 2, DT[:failed].size
assert_equal [0, 2], DT[:consumed]
assert_equal [true], DT[:in_transaction]
assert_equal [elements[1]], Karafka::Admin.read_topic(DT.topics[1], 0, 10).map(&:raw_payload)
