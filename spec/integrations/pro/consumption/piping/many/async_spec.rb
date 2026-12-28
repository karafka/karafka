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

# We should be able to pipe a whole batch with `#pipe_many_async` to a different topic.
# Every message has to arrive in the source order of its partition with its raw payload,
# its key (or the source partition number when it has none) and the source headers.

setup_karafka

class Consumer1 < Karafka::BaseConsumer
  def consume
    DT[:calls] << messages.size
    pipe_many_async(topic: DT.topics[1], messages: messages)
  end
end

class Consumer2 < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:piped] << message
    end
  end
end

draw_topics do
  topic DT.topics[0] do
    partitions 2
  end

  topic DT.topics[1] do
    # A single target partition keeps the per-source-partition order we assert below
    partitions 1
  end
end

draw_routes do
  consumer_group DT.group do
    topic DT.topics[0] do
      consumer Consumer1
    end
  end

  topic DT.topics[1] do
    consumer Consumer2
  end
end

KEYED = 25
SETS = [DT.uuids(50), DT.uuids(50)].freeze

2.times do |partition|
  messages = SETS[partition].each_with_index.map do |payload, index|
    message = { topic: DT.topic, payload: payload, partition: partition }
    message[:key] = "key#{partition}" if index < KEYED
    message
  end

  Karafka.producer.produce_many_sync(messages)
end

start_karafka_and_wait_until do
  DT[:piped].size >= 100
end

assert_equal 100, DT[:piped].size
assert_equal 100, DT[:calls].sum
# At least one call has to pipe more than one message, otherwise the batch path was not used
assert DT[:calls].max > 1

2.times do |partition|
  piped = DT[:piped].select do |message|
    message.headers["source_partition"] == partition.to_s
  end

  assert_equal 50, piped.size
  assert_equal SETS[partition], piped.map(&:raw_payload)
  assert_equal (0..49).to_a, piped.map { |message| message.headers["source_offset"].to_i }

  piped.each_with_index do |message, index|
    expected_key = if index < KEYED
      "key#{partition}"
    else
      partition.to_s
    end

    assert_equal expected_key, message.key
    assert_equal DT.topics[0], message.headers["source_topic"]
    assert_equal DT.group, message.headers["source_consumer_group"]
  end
end
