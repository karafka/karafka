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

# A user subscriber that raises on `rebalance.partitions_assigned` must not make
# `#offset_metadata` unavailable for a partition that a cooperative rebalance adds to the ones this
# process already has and already cached the metadata of.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_assigned.error]) do |config|
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
end

Karafka.monitor.subscribe("rebalance.partitions_assigned") do
  DT[:raises] << true
  raise StandardError, "raising assigned subscriber"
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:metadata][partition] = offset_metadata
  end
end

DT[:metadata] = {}

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

2.times { |partition| produce_many(DT.topic, DT.uuids(2), partition: partition) }

other = setup_rdkafka_consumer("partition.assignment.strategy": "cooperative-sticky")
other.subscribe(DT.topic)
other.poll(100) until other.assignment.to_h.fetch(DT.topic, []).size == 2

other.commit(
  Rdkafka::Consumer::TopicPartitionList.new(
    DT.topic => Array.new(2) { |partition| Rdkafka::Consumer::Partition.new(partition, 1, 0, "other") }
  )
)

other_thread = Thread.new do
  other.poll(100) until DT[:metadata].size == 1
  other.close
end

start_karafka_and_wait_until do
  DT[:metadata].size >= 2
end

other_thread.join(10) || raise

assert DT[:raises].size >= 2
assert_equal({ 0 => "other", 1 => "other" }, DT[:metadata].sort.to_h)
