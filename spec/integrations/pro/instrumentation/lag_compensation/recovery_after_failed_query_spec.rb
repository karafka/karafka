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

# Lag compensation recovers from a failed offsets query. The refresher rescues any query error and
# leaves the retry to the next interval, so a partition paused past the pause age keeps reporting its
# frozen librdkafka lag while the queries fail, and its compensated consumer_lag grows to the real
# backlog once a query succeeds. Each failure is published as `lag_compensation.refresher.error` and
# never reaches the listener loop, so the other partitions keep being consumed throughout.

setup_karafka(allow_errors: ["lag_compensation.refresher.error"]) do |config|
  config.max_messages = 1
  config.kafka[:"statistics.interval.ms"] = 500
  config.internal.statistics.consumer_groups.lag_compensation.interval = 1_000
  config.internal.statistics.consumer_groups.lag_compensation.pause_age = 5_000
end

# Fail the first three offsets queries the refresher makes, then let the rest through. The refresher
# runs on the listener thread inside `client.events_poll`, so a leaked error would reset the client
# and drop the pause; its own rescue must contain it.
module FailingOffsetsQuery
  def read_partition_offsets(topic_partition_offsets)
    if DT[:failed_queries].size < 3
      DT[:failed_queries] << true

      raise Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT)
    end

    super
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(FailingOffsetsQuery)

class Consumer < Karafka::BaseConsumer
  def consume
    partition = messages.metadata.partition
    mark_as_consumed!(messages.last)

    DT[:"consumed_#{partition}"] << true

    return unless partition.zero?
    return if DT.key?(:paused_0)

    pause(messages.last.offset, 1_000_000)
    DT[:paused_0] = true
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  event[:statistics]["topics"].each do |_, topic_values|
    topic_values["partitions"].each do |partition_name, partition_values|
      next if partition_name == "-1"

      DT[:"lag_#{partition_name}"] << partition_values["consumer_lag"]
    end
  end
end

# Snapshot the paused partition's lag and the active partition's progress at each refresher error, so
# we can prove the lag stayed frozen and the active partition kept being consumed while the failures
# were happening.
Karafka::App.monitor.subscribe("error.occurred") do |event|
  next unless event[:type] == "lag_compensation.refresher.error"

  DT[:refresher_errors] << event[:error]
  DT[:lag_0_at_errors] << DT[:lag_0].max.to_i
  DT[:consumed_1_at_errors] << DT[:consumed_1].size
end

draw_topics do
  topic(DT.topic) { partitions(2) }
end

draw_routes(Consumer)

2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }

# Keep producing to both partitions after the pause so the paused partition's real backlog grows well
# past its frozen lag. The producer stops once recovery is observed, before the server shuts down.
Thread.new do
  sleep(0.1) until DT.key?(:paused_0)

  loop do
    2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }
    sleep(0.3)

    break if DT[:refresher_errors].size >= 3 && DT[:lag_0].max.to_i >= 15
  end
end

start_karafka_and_wait_until do
  DT[:refresher_errors].size >= 3 && DT[:lag_0].max.to_i >= 15
end

# Each forced query failure is published as its own error event
assert_equal(3, DT[:failed_queries].size)
assert_equal(3, DT[:refresher_errors].size)
# The active partition kept being consumed while the queries failed and after they ended
assert(DT[:consumed_1_at_errors].last > DT[:consumed_1_at_errors].first)
assert(DT[:consumed_1].size > DT[:consumed_1_at_errors].last)
# The paused partition's lag stayed frozen through the failures, then grew to the real backlog
assert(DT[:lag_0_at_errors].max <= 5, "lag not frozen during failures: #{DT[:lag_0_at_errors]}")
assert(DT[:lag_0].max >= 15, "compensated lag did not recover: max #{DT[:lag_0].max}")
