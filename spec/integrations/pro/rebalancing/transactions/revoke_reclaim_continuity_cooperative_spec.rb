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

# When a consumer goes into a cooperative-sticky rebalance and gets the partitions back,
# it should not have duplicated data.

setup_karafka(allow_errors: true) do |config|
  config.max_messages = 100
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
end

DT[:all] = {}
DT[:data] = {}
MUTEX = Mutex.new

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

class Consumer < Karafka::BaseConsumer
  def initialized
    @buffer = []
  end

  def consume
    cycled = !DT[:attempts].empty?
    offsets = []
    counters = []

    transaction do
      messages.each do |message|
        raise if @buffer.include?(message.offset)

        offsets << message.offset
        counters << message.raw_payload.to_i
        produce_async(topic: DT.topics[1], payload: message.raw_payload)
      end

      mark_as_consumed(messages.last) unless DT.key?(:marked)
    end

    # Keep marking through the first rebalance cycle, so rebalances meet open marking transactions
    DT[:marked] = true if cycled
    @buffer.concat(offsets)

    # Only batches of committed transactions are recorded, so a lost retry of an aborted batch
    # leaves a gap
    MUTEX.synchronize do
      (DT[:all][partition] ||= []).concat(offsets)
      (DT[:data][partition] ||= []).concat(counters)
    end
  end
end

draw_topics do
  topic DT.topics[0] do
    partitions 2
  end
end

draw_routes do
  topic DT.topics[0] do
    manual_offset_management(true)
    consumer Consumer
  end

  topic DT.topics[1] do
    active false
  end
end

Thread.new do
  base = -1

  loop do
    accu = []

    100.times { accu << base += 1 }

    accu.map!(&:to_s)

    produce_many(DT.topic, accu, partition: 0)
    produce_many(DT.topic, accu, partition: 1)

    sleep(rand)
  rescue WaterDrop::Errors::ProducerClosedError, Rdkafka::ClosedProducerError
    break
  end
end

consumer = setup_rdkafka_consumer("partition.assignment.strategy": "cooperative-sticky")

other = Thread.new do
  # Rebalance only once Karafka committed a batch of each partition
  sleep(0.1) until MUTEX.synchronize { DT[:all].size } >= 2

  loop do
    consumer.subscribe(DT.topic)
    consumer.each { break }

    10.times { break if consumer.poll(1_000) }

    consumer.unsubscribe
    consumer.poll(1_000)

    DT[:attempts] << true

    break if DT[:attempts].size >= 3
  end
end

start_karafka_and_wait_until do
  DT[:attempts].size >= 3
end

other.join(10) || raise

consumer.close

# A rebalance can bump the generation while a transaction is open. Its offset commit then fails
# with illegal_generation, the transaction aborts and the batch is consumed again.
DT[:errors].each do |error|
  assert(error.is_a?(Rdkafka::RdkafkaError), error)
  assert_equal(:illegal_generation, error.code, error)
end

assert_equal([0, 1], DT[:all].keys.sort)

# This ensures we do not skip over offsets, starting from the first one
# The +1 range is for the transactional marker
DT[:all].each do |partition, offsets|
  sorted = offsets.uniq.sort
  previous = -1

  sorted.each do |offset|
    assert(
      (offset - previous) <= 2,
      [previous, offset, partition]
    )

    previous = offset
  end
end

# This ensures we do not skip over messages
DT[:data].each do |partition, counters|
  sorted = counters.uniq.sort
  previous = -1

  sorted.each do |count|
    assert_equal(
      previous + 1,
      count,
      [previous, count, partition]
    )

    previous = count
  end
end
