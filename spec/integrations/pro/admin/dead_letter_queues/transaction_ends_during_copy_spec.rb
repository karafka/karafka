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

# A copy ends at the last stable offset it read, even when the open transaction that held that
# offset back commits after the copy read the offsets but before it reads the messages. The copy
# reads the last stable offset (10) as the upper bound of the range, so it copies offsets 3 to 9 and
# not the messages the transaction commits in the meantime.

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 2, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

dlq = DT.topics[0]
target = DT.topics[1]

# 10 plain messages, then 5 in an open transaction, then 5 plain. The open transaction holds
# partition 1's last stable offset at 10, so a copy that reads the offsets now ends at 10.
produce_many(dlq, Array.new(10) { |i| i.to_s }, partition: 1)

transactional_producer = WaterDrop::Producer.new do |producer_config|
  producer_config.kafka = {
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "transactional.id": SecureRandom.uuid
  }
end

# The transaction writes offsets 10-14 of partition 1 and commits once the copy's iterator runs.
transaction = Thread.new do
  transactional_producer.transaction do
    5.times { |i| transactional_producer.produce_sync(topic: dlq, partition: 1, payload: "t#{i}") }

    DT[:open] = true

    sleep(0.1) until DT.key?(:done)
  end
end

sleep(0.1) until DT.key?(:open)

produce_many(dlq, Array.new(5) { |i| "p#{i}" }, partition: 1)

# The iterator runs after `copy` has read the offsets. Commit the transaction here, after those
# reads and before the first message is read, and wait until the whole range is committed. The copy
# must still stop at the last stable offset it read (10) and not follow the now-committed messages
# to the high watermark (20).
Karafka::Pro::Iterator.prepend(
  Module.new do
    def each
      DT[:hook_ran] = true
      DT[:done] = true

      # Wait until the commit marker lands and the last stable offset reaches the high watermark.
      # The marker is written after the high watermark read here, so the last stable offset ends up
      # past it: compare with >=, an equality would wait out the loop when the marker is late.
      high = Karafka::Admin.read_watermark_offsets(DT.topics[0], 1).last
      DT[:committed] = false
      50.times do
        lso = Karafka::Admin.read_partition_offsets(
          { DT.topics[0] => [{ partition: 1, offset: :latest }] },
          isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED
        ).first.fetch(:offset)

        if lso >= high
          DT[:committed] = true
          break
        end

        sleep(0.1)
      end

      super
    end
  end
)

# Bounded so a regression that makes the copy wait for the transaction fails instead of hanging.
run = Thread.new do
  Karafka::Pro::Admin::DeadLetterQueues.copy(dlq, target_topic_name: target, partitions: [1], start_offset: 3)
end

copied = run.join(15) ? run.value : nil

DT[:done] = true
transaction.join
transactional_producer.close

assert_equal true, DT[:hook_ran]
assert_equal true, DT[:committed]
assert_equal 7, copied
assert_equal %w[3 4 5 6 7 8 9], Karafka::Admin.read_topic(target, 0, 100, 0).map(&:raw_payload)
