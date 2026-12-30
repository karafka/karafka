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

# With multiplexing, several clients of one process drain at the same time. Each of them should
# drain its own partitions, and every partition should be consumed with no gap.

PARTITIONS = 4
PER_PARTITION = 500

setup_karafka do |config|
  config.concurrency = 4
  config.max_messages = 50
  config.kafka[:"max.partition.fetch.bytes"] = 1_024
end

module TrackClientDrains
  private

  def drain(...)
    size = @buffer.size
    result = super
    DT[:drained_by] << id if @buffer.size > size
    result
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(TrackClientDrains)

class Consumer < Karafka::BaseConsumer
  def consume
    # Lets librdkafka prefetch and the other client join
    sleep(0.2)

    offsets = messages.map(&:offset)
    DT[:batches] << offsets
    DT[partition].concat(offsets)
  end
end

draw_topics do
  topic DT.topic do
    partitions PARTITIONS
  end
end

draw_routes(create_topics: false) do
  subscription_group :sg do
    multiplexing(max: 2)

    topic DT.topic do
      consumer Consumer
    end
  end
end

PARTITIONS.times do |partition|
  produce_many(DT.topic, DT.uuids(PER_PARTITION), partition: partition)
end

start_karafka_and_wait_until do
  PARTITIONS.times.all? { |partition| DT[partition].uniq.size >= PER_PARTITION }
end

assert_equal 2, DT[:drained_by].uniq.size

PARTITIONS.times do |partition|
  assert_equal (0...PER_PARTITION).to_a, DT[partition].uniq.sort
end

DT[:batches].each { |batch| assert_equal (batch.first..batch.last).to_a, batch }
