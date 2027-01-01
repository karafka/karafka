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

# With manual offset management, a consumer that marks with a transactional producer and stops on
# a `false` from `#mark_as_consumed!` should not skip messages when a cooperative rebalance bumps the
# generation while it keeps the partition

setup_karafka do |config|
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.max_messages = 50
end

Karafka.producer.monitor.subscribe("error.occurred") do |event|
  DT[:rejected] << event[:error].code
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      # Keeps the batch running long enough for a rebalance to happen while it is processed
      sleep(0.002)

      DT[partition] << message.offset

      next if mark_as_consumed!(message)

      DT[:false_marks] << [partition, message.offset] unless revoked?

      return
    end
  end
end

draw_topics do
  topic DT.topic do
    partitions 4
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    manual_offset_management(true)
  end
end

4.times do |partition|
  produce_many(DT.topic, DT.uuids(20_000), partition: partition)
end

other = Thread.new do
  sleep(0.1) until (0..3).any? { |partition| DT.key?(partition) }

  30.times do
    break if DT[:rejected].count(:illegal_generation) >= 3

    consumer = setup_rdkafka_consumer("partition.assignment.strategy": "cooperative-sticky")
    consumer.subscribe(DT.topic)
    # When it closes while joining, it does not leave and the group waits for its session to end
    100.times { consumer.assignment.empty? ? consumer.poll(100) : break }
    consumer.close
  end

  DT[:done] << true
end

start_karafka_and_wait_until do
  DT.key?(:done)
end

other.join

assert(DT[:rejected].include?(:illegal_generation))
assert_equal [], DT[:false_marks]

committed = Karafka::Admin.read_lags_with_offsets.fetch(DT.group).fetch(DT.topic)

assert(committed.values.any? { |details| details.fetch(:offset).positive? })

committed.each do |partition, details|
  assert_equal [], (0...details.fetch(:offset)).to_a - DT[partition]
end
