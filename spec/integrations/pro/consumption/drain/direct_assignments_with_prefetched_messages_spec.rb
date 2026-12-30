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

# With direct assignments there is no consumer group rebalance. Drained messages of the assigned
# partitions should be consumed in order, with no gap and no duplicate, also after a retry.

PARTITIONS = 3
PER_PARTITION = 300

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.concurrency = 3
  config.max_messages = 50
  config.kafka[:"max.partition.fetch.bytes"] = 1_024
end

track_drains

class Consumer < Karafka::BaseConsumer
  def consume
    # Lets librdkafka prefetch messages of all the partitions
    unless DT.key?(:slowed)
      DT[:slowed] = true
      sleep(3)
    end

    if partition == 1 && messages.first.offset >= 100 && !DT.key?(:raised)
      DT[:raised] = messages.first.offset

      raise StandardError
    end

    DT[partition].concat(messages.map(&:offset))
  end
end

draw_topics do
  topic DT.topic do
    partitions PARTITIONS
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
    assign(true)
  end
end

PARTITIONS.times do |partition|
  produce_many(DT.topic, DT.uuids(PER_PARTITION), partition: partition)
end

start_karafka_and_wait_until do
  PARTITIONS.times.all? { |partition| DT[partition].size >= PER_PARTITION }
end

assert DT.key?(:raised)
assert DT[:drains].any?(&:positive?)

PARTITIONS.times do |partition|
  assert_equal (0...PER_PARTITION).to_a, DT[partition]
end
