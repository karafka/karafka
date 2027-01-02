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

# When parallel segments define a named, dynamically multiplexed subscription group, each segment
# should start its own connections, consume its own messages and shut down

setup_karafka do |config|
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[topic.group.segment_id] << message.raw_key }
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  consumer_group DT.group do
    parallel_segments(
      count: 3,
      partitioner: ->(message) { message.raw_key }
    )

    subscription_group "mx" do
      multiplexing(min: 1, max: 4, boot: 2)

      topic DT.topic do
        consumer Consumer
      end
    end
  end
end

keys = Array.new(30, &:to_s)

Karafka.producer.produce_many_sync(
  keys.map.with_index { |key, i| { topic: DT.topic, key: key, payload: key, partition: i % 2 } }
)

start_karafka_and_wait_until do
  3.times.sum { |segment_id| DT[segment_id].size } >= keys.size
end

3.times do |segment_id|
  expected = keys.select { |key| key.sum % 3 == segment_id }

  assert !expected.empty?
  assert_equal expected.sort, DT[segment_id].sort
end
