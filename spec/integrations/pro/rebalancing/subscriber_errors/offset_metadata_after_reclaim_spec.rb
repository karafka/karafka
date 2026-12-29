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

# A user subscriber that raises on the rebalance events must not make `#offset_metadata` return
# the metadata cached before another process took the partition over and committed its own.

setup_karafka(
  allow_errors: %w[
    callbacks.rebalance.partitions_assigned.error
    callbacks.rebalance.partitions_revoked.error
  ]
) do |config|
  config.max_messages = 1
end

%w[rebalance.partitions_assigned rebalance.partitions_revoked].each do |event_name|
  Karafka.monitor.subscribe(event_name) do
    DT[:raises] << event_name
    raise StandardError, "raising rebalance subscriber"
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    if DT.key?(:taken)
      DT[:after][partition] ||= offset_metadata
    else
      mark_as_consumed!(messages.last, "own")
      DT[:before][partition] = offset_metadata
    end
  end
end

DT[:before] = {}
DT[:after] = {}

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }

other = setup_rdkafka_consumer

other_thread = Thread.new do
  sleep(0.1) until DT[:before].size >= 2

  other.subscribe(DT.topic)
  taken = []

  until taken.size == 1
    other.poll(100)
    taken = other.assignment.to_h.fetch(DT.topic, []).map(&:partition)
  end

  other.commit(
    Rdkafka::Consumer::TopicPartitionList.new(
      DT.topic => [Rdkafka::Consumer::Partition.new(taken.first, 1, 0, "other")]
    )
  )

  DT[:taken] = taken.first
  other.close
  produce(DT.topic, DT.uuid, partition: taken.first)
end

start_karafka_and_wait_until do
  DT.key?(:taken) && DT[:after].key?(DT[:taken])
end

other_thread.join(10) || raise

assert DT[:raises].include?("rebalance.partitions_revoked")
assert_equal "other", DT[:after][DT[:taken]]
