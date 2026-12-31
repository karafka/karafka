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

# A copy that starts past the last stable offset of a partition must copy 0 from it and return at
# once, instead of waiting for the open transaction that holds the last stable offset back. The
# other partitions of the same call still copy in full.

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 2, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

dlq = DT.topics[0]
target = DT.topics[1]

# Payloads carry their partition prefix so the copy target shows which partition each came from.
produce_many(dlq, Array.new(10) { |i| "0-#{i}" }, partition: 0)
produce_many(dlq, Array.new(20) { |i| "1-#{i}" }, partition: 1)

transactional_producer = WaterDrop::Producer.new do |producer_config|
  producer_config.kafka = {
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "transactional.id": SecureRandom.uuid
  }
end

# The transaction writes offsets 10-14 of partition 0 and stays open until the main thread is done
# measuring. Its first offset holds partition 0's last stable offset at 10, so a copy starting at
# 12 can never reach the end of the partition while the transaction is open.
transaction = Thread.new do
  transactional_producer.transaction do
    5.times do |i|
      transactional_producer.produce_sync(topic: dlq, partition: 0, payload: "0-#{10 + i}")
    end

    DT[:open] = true

    sleep(0.1) until DT.key?(:done)
  end
end

sleep(0.1) until DT.key?(:open)

produce_many(dlq, Array.new(5) { |i| "0-#{15 + i}" }, partition: 0)

# Every copy made while the transaction is open runs in a thread bounded by a join, so a regression
# that makes it wait for the open transaction fails the assertion instead of hanging, and the
# transaction is always released before the assertions. Returns the copied count, or nil when the
# copy did not return in time.
bounded_copy = lambda do |**options|
  thread = Thread.new do
    Karafka::Pro::Admin::DeadLetterQueues.copy(dlq, target_topic_name: target, **options)
  end

  thread.join(15) ? thread.value : nil
end

# Read the target right after this copy: the later copies append to the same target partition.
both_copied = bounded_copy.call(partitions: [1, 0], start_offset: 12, end_offset: 20)
both_payloads = both_copied ? Karafka::Admin.read_topic(target, 0, 100, 0).map(&:raw_payload) : []
past_copied = bounded_copy.call(partitions: [0], start_offset: 12, end_offset: 20)
at_lso = bounded_copy.call(partitions: [0], start_offset: 10, end_offset: 20)
before_lso = bounded_copy.call(partitions: [0], start_offset: 0, end_offset: 20)

DT[:done] = true
transaction.join
transactional_producer.close

# A commit can return before its marker is written, so wait until a read_committed read of partition
# 0 reaches the high watermark before copying the now-stable range. The marker can land after the
# high watermark read here, and the last stable offset then ends up past it: compare with >=.
high = Karafka::Admin.read_watermark_offsets(dlq, 0).last
50.times do
  lso = Karafka::Admin.read_partition_offsets(
    { dlq => [{ partition: 0, offset: :latest }] },
    isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED
  ).first.fetch(:offset)

  break if lso >= high

  sleep(0.1)
end

after_commit = Karafka::Pro::Admin::DeadLetterQueues.copy(
  dlq, target_topic_name: target, partitions: [0], start_offset: 12, end_offset: 20
)

assert_equal 8, both_copied
assert_equal %w[1-12 1-13 1-14 1-15 1-16 1-17 1-18 1-19], both_payloads
assert_equal 0, past_copied
assert_equal 0, at_lso
assert_equal 10, before_lso
assert_equal 8, after_commit
