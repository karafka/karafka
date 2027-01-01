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

# An admin reading with `read_uncommitted` reaches the high watermark, not the last stable offset, so
# a copy starting inside an open transaction still copies the whole range while it is open.

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

dlq = DT.topics[0]
target = DT.topics[1]

produce_many(dlq, Array.new(10) { |i| i.to_s }, partition: 0)

transactional_producer = WaterDrop::Producer.new do |producer_config|
  producer_config.kafka = {
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "transactional.id": SecureRandom.uuid
  }
end

transaction = Thread.new do
  transactional_producer.transaction do
    5.times { |i| transactional_producer.produce_sync(topic: dlq, partition: 0, payload: "t#{i}") }

    DT[:open] = true

    sleep(0.1) until DT.key?(:done)
  end
end

sleep(0.1) until DT.key?(:open)

produce_many(dlq, Array.new(5) { |i| "p#{i}" }, partition: 0)

# Bounded so a regression that makes the copy wait fails instead of hanging. The custom `kafka`
# configuration requires an explicit producer, which dispatches to the same app cluster.
run = Thread.new do
  admin = Karafka::Pro::Admin::DeadLetterQueues.new(kafka: { "isolation.level": "read_uncommitted" })

  admin.copy(dlq, target_topic_name: target, start_offset: 12, end_offset: 20, producer: Karafka.producer)
end

copied = run.join(15) ? run.value : nil

DT[:done] = true
transaction.join
transactional_producer.close

assert_equal 8, copied
