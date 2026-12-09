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

# Test KIP-848 with Long Running Jobs to ensure that when a rebalance occurs
# during long-running consumption with the new protocol, the consumer is properly
# notified via both #revoked and #revoked? methods

setup_karafka(consumer_group_protocol: true) do |config|
  # Remove session timeout and configure max poll interval
  config.kafka.delete(:"session.timeout.ms")
  config.kafka[:"max.poll.interval.ms"] = 10_000
end

DT[:started] = Set.new
DT[:revoked] = Set.new
DT[:revoked_method] = Set.new
MUTEX = Mutex.new

class Consumer < Karafka::BaseConsumer
  def consume
    MUTEX.synchronize { DT[:started] << partition }

    until MUTEX.synchronize { DT[:revoked].any? }
      sleep(1)

      next unless revoked?

      MUTEX.synchronize { DT[:revoked] << true }
    end
  end

  def revoked
    MUTEX.synchronize { DT[:revoked_method] << true }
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
    long_running_job true
  end
end

2.times do |partition|
  produce(DT.topic, "p#{partition}", partition: partition)
end

thread = Thread.new do
  sleep(0.1) until MUTEX.synchronize { DT[:started].size } >= 2

  consumer = Rdkafka::Config.new(
    Karafka::Setup::AttributesMap.consumer(
      "bootstrap.servers": Karafka::App.config.kafka[:"bootstrap.servers"],
      "group.id": Karafka::App.routes.first.id,
      "group.protocol": "consumer"
    )
  ).consumer
  consumer.subscribe(DT.topic)
  10.times { consumer.poll(1_000) }
  consumer.close
end

start_karafka_and_wait_until do
  MUTEX.synchronize { DT[:revoked].any? } && DT.key?(:revoked_method)
end

thread.join

# Only one partition should be revoked
assert_equal 1, DT[:revoked].size
assert_equal 1, DT[:revoked_method].size
