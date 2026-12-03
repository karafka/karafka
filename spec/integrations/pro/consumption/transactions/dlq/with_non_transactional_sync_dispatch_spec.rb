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

# With a transactional producer, `transactional: false` and `dispatch_method: :produce_sync`,
# the DLQ dispatch and the offset marking should not share one transaction. The dispatch should
# run outside of a transaction (WaterDrop wraps it on its own) and the offset should be stored in
# a separate transaction.

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.kafka[:"transactional.id"] = SecureRandom.uuid
end

class Consumer < Karafka::BaseConsumer
  def consume
    raise StandardError
  end
end

class DlqConsumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:broken] << message.headers["source_offset"].to_i
    end
  end
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    dead_letter_queue(
      topic: DT.topics[1],
      max_retries: 0,
      transactional: false,
      dispatch_method: :produce_sync
    )
  end

  topic DT.topics[1] do
    consumer DlqConsumer
  end
end

Karafka.monitor.subscribe("dead_letter_queue.dispatched") do |event|
  DT[:dispatched_in_transaction] << event[:caller].producer.transaction?
end

%w[sync async].each do |method|
  Karafka.producer.monitor.subscribe("message.produced_#{method}") do |event|
    next unless event[:message][:topic] == DT.topics[1]

    DT[:"produced_#{method}"] << 1
  end
end

Karafka.monitor.subscribe("consumer.consuming.transaction") do |event|
  next unless event[:caller].topic.name == DT.topics[0]

  DT[:source_transactions] << 1
end

produce_many(DT.topics[0], DT.uuids(3))

start_karafka_and_wait_until do
  DT[:broken].size >= 3
end

dispatched = Karafka::Admin
  .new(kafka: { "isolation.level": "read_committed" })
  .read_topic(DT.topics[1], 0, 10)

assert_equal [0, 1, 2], dispatched.map { |message| message.headers["source_offset"].to_i }

dispatched.each do |message|
  assert_equal DT.topics[0], message.headers["source_topic"]
  assert_equal "0", message.headers["source_partition"]
  assert_equal Karafka::App.routes.first.id, message.headers["source_consumer_group"]
end

assert_equal [0, 1, 2], DT[:broken]
assert_equal 3, fetch_next_offset(DT.topics[0])
# The dispatch itself does not run inside of a transaction
assert_equal [false, false, false], DT[:dispatched_in_transaction]
# A transactional producer still stores each offset in its own Karafka transaction
assert_equal 3, DT[:source_transactions].size
# Dispatch uses the configured method
assert_equal 3, DT[:produced_sync].size
assert DT[:produced_async].empty?
