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

# With manual offset management, a consumer that stops on a `false` from `#mark_as_consumed!` should
# not skip messages when a cooperative rebalance bumps the generation while it keeps the partition

# A sync commit can also fail with `rebalance_in_progress`. It raises, so the batch is retried
setup_karafka(
  allow_errors: %w[consumer.consume.error connection.client.commit_offsets.error]
) do |config|
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
  config.max_messages = 200
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error].code
end

module CommitsTracker
  def commit(*)
    super
  rescue Rdkafka::RdkafkaError => e
    DT[:rejected] << true if e.code == :illegal_generation

    raise
  end
end

Rdkafka::Consumer.prepend(CommitsTracker)

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      # Keeps the batch running long enough for a rebalance to happen while it is processed
      sleep(0.001)

      DT[partition] << message.offset

      next if mark_as_consumed!(message)

      DT[:false_marks] << [partition, message.offset] unless revoked?

      return
    end
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    manual_offset_management(true)
  end
end

2.times do |partition|
  produce_many(DT.topic, DT.uuids(20_000), partition: partition)
end

other = Thread.new do
  sleep(0.1) until DT.key?(0) || DT.key?(1)

  until DT[:rejected].size >= 2
    consumer = setup_rdkafka_consumer(
      "partition.assignment.strategy": "cooperative-sticky",
      # When it closes while joining, it does not leave and the group waits for its session to end
      "session.timeout.ms": 6_000,
      "max.poll.interval.ms": 6_000
    )
    consumer.subscribe(DT.topic)
    20.times { consumer.poll(100) }
    consumer.close
  end

  DT[:done] << true
end

start_karafka_and_wait_until do
  DT.key?(:done)
end

other.join

assert_equal [], DT[:false_marks]
assert_equal [], DT[:errors].uniq - %i[rebalance_in_progress]

committed = Karafka::Admin.read_lags_with_offsets.fetch(DT.group).fetch(DT.topic)

assert(committed.values.any? { |details| details.fetch(:offset).positive? })

committed.each do |partition, details|
  assert_equal [], (0...details.fetch(:offset)).to_a - DT[partition]
end
