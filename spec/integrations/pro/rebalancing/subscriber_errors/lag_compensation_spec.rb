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

# A user subscriber registered in the setup block that raises on `rebalance.partitions_revoked`
# must not make the statistics keep reporting refreshed offsets of a paused partition that another
# process took over.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoked.error]) do |config|
  config.max_messages = 1
  config.kafka[:"statistics.interval.ms"] = 500
  config.internal.statistics.consumer_groups.lag_compensation.interval = 1_000
  config.internal.statistics.consumer_groups.lag_compensation.pause_age = 5_000

  config.monitor.subscribe("rebalance.partitions_revoked") do
    DT[:raises] << true
    raise StandardError, "raising revoked subscriber"
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    mark_as_consumed!(messages.last)
    pause(messages.last.offset + 1, 1_000_000)
    DT[:paused] << partition
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event[:statistics]["topics"].fetch(DT.topic, {}).fetch("partitions", {})

  DT[:lags] << [0, 1].to_h { |partition| [partition, partitions.dig(partition.to_s, "consumer_lag")] }
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }

other = setup_rdkafka_consumer

other_thread = Thread.new do
  sleep(0.1) until DT[:paused].uniq.size >= 2

  2.times { |partition| produce_many(DT.topic, DT.uuids(20), partition: partition) }

  # Both partitions are paused, so only the compensation can report the new messages
  sleep(0.1) until DT[:lags].last&.values == [20, 20]

  other.subscribe(DT.topic)

  until DT.key?(:done)
    other.poll(100)

    next if DT.key?(:taken)

    taken = other.assignment.to_h.fetch(DT.topic, []).map(&:partition)

    next unless taken.size == 1

    DT[:emits] = DT[:lags].size
    DT[:taken] = taken.first
  end
end

start_karafka_and_wait_until do
  # Skip the emissions from around the rebalance itself
  next false unless DT.key?(:taken) && DT[:lags].size >= DT[:emits] + 6

  DT[:lag] = DT[:lags].last[DT[:taken]]
  DT[:done] = true
end

other_thread.join(10) || raise
other.close

assert !DT[:raises].empty?
# Nothing refreshes the lost partition anymore, so it goes back to what librdkafka last fetched
assert_equal 0, DT[:lag]
