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

# `#enhance_pipe_message` has to be applied to every message of a `#pipe_many_async` batch.

setup_karafka

class Consumer1 < Karafka::BaseConsumer
  def consume
    DT[:calls] << messages.size
    pipe_many_async(topic: DT.topics[1], messages: messages)
  end

  private

  def enhance_pipe_message(pipe_message_hash, message)
    pipe_message_hash[:headers]["extra_data"] = "1"
    pipe_message_hash[:headers]["extra_test"] = message.raw_payload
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
  topic DT.topics[1] do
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

PAYLOADS = DT.uuids(50)

produce_many(DT.topic, PAYLOADS)

start_karafka_and_wait_until do
  DT[:piped].size >= 50
end

assert_equal 50, DT[:piped].size
# At least one call has to pipe more than one message, otherwise the batch path was not used
assert DT[:calls].max > 1

DT[:piped].each_with_index do |message, index|
  headers = message.headers

  assert_equal "1", headers["extra_data"]
  assert_equal message.raw_payload, headers["extra_test"]
  assert_equal DT.topics[0], headers["source_topic"]
  assert_equal "0", headers["source_partition"]
  assert_equal index.to_s, headers["source_offset"]
  assert_equal DT.group, headers["source_consumer_group"]
end
