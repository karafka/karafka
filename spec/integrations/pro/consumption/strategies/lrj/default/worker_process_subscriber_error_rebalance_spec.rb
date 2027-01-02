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

# When a rebalance happens while batches of a Long-Running Jobs topic are retried after a
# `worker.process` subscriber error, no messages should be skipped and no partition should be stuck

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
  config.concurrency = 2
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[partition] << message.offset }
  end

  def revoked
    DT[:revoked] << partition
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  job = event[:job]

  next unless job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Consume)
  next unless job.messages.first.offset == 1
  next if DT.key?(:rebalanced)

  DT[:failed] << job.messages.first.partition

  raise "subscriber error"
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
    long_running_job true
  end
end

2.times { |partition| produce_many(DT.topic, DT.uuids(4), partition: partition) }

started_at = Time.now

start_karafka_and_wait_until do
  if DT[:failed].uniq.size == 2 && !DT.key?(:rebalanced)
    other = setup_rdkafka_consumer
    other.subscribe(DT.topic)
    joining_at = Time.now
    other.poll(100) while other.assignment.empty? && Time.now - joining_at < 20
    other.close
    DT[:rebalanced] = true
  end

  [0, 1].all? { |partition| DT[partition].include?(3) } || Time.now - started_at > 50
end

assert DT[:revoked].any?

lags = Karafka::Admin.read_lags_with_offsets.fetch(Karafka::App.routes.first.id).fetch(DT.topic)

2.times do |partition|
  assert_equal [0, 1, 2, 3], DT[partition].uniq
  assert_equal 4, lags[partition][:offset]
end
