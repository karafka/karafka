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

# Karafka should correctly handle transactional producers from a ConnectionPool with
# multiplexing, ensuring transactional integrity across concurrent consumers

Bundler.require(:default)

mod = Module.new do
  class << self
    def token
      ENV.fetch("KARAFKA_PRO_LICENSE_TOKEN")
    end

    def version
      "1.0.0"
    end
  end
end

Karafka.const_set(:License, mod)
require "karafka/pro/loader"

Karafka::Pro::Loader.require_all

setup_karafka do |config|
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.concurrency = 10
  config.max_messages = 20
end

DP = -> { produce_many(DT.topic, DT.uuids(50)) }
DT[:accu] = Hash.new { |h, k| h[k] = [] }

PRODUCERS = ConnectionPool.new(size: 5, timeout: 5) do
  me = WaterDrop::Producer.new do |producer_config|
    producer_config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
    producer_config.logger = Karafka::App.config.logger
    producer_config.kafka[:"transactional.id"] = SecureRandom.uuid
    producer_config.max_wait_timeout = 120_000 # 2 minutes
  end

  me.monitor.subscribe(Karafka::Instrumentation::LoggerListener.new)

  # Crash on any producer errors
  me.monitor.subscribe("error.occurred") do |event|
    exit 10
  end

  me
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      PRODUCERS.with do |producer|
        committed = false

        transaction(producer) do
          produce_async(topic: DT.topic, payload: "")
          mark_as_consumed(message)
          committed = true
        end

        DT[:accu][message.partition] << 1 if committed
      end

      mark_as_consumed!(message)
    end

    DP.call
  end
end

draw_topics do
  topic DT.topic do
    partitions 5
  end
end

draw_routes do
  consumer_group DT.group do
    multiplexing(max: 5)

    topic DT.topic do
      consumer Consumer
    end
  end
end

# Produce once all multiplexed connections are assigned, so no rebalance hits a transaction
Thread.new do
  sleep(0.1) until Karafka::App.assignments.size >= 5

  DP.call
end

start_karafka_and_wait_until do
  # Require data for all 5 partitions: `all?` alone is true on an empty collector
  DT[:accu].size >= 5 && DT[:accu].values.all? { |acc| acc.size >= 100 }
end

# The wait counts committed transactions, but prove it against Kafka: read each partition
# up to its high watermark and count the committed transactional produces (empty payload).
# An aborted or empty transaction commits none, so a spec that only counts attempts fails.
committed = (0...5).sum do |partition|
  high = Karafka::Admin.read_watermark_offsets(DT.topic, partition).last
  messages = Karafka::Admin.read_topic(
    DT.topic, partition, high, 0, "isolation.level": "read_committed"
  )

  messages.count { |message| message.raw_payload == "" }
end

assert committed == DT[:accu].values.sum(&:size)
