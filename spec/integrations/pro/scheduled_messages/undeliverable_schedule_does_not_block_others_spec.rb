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

# Undeliverable schedules must not starve the schedules behind them. A schedule targeting a
# partition that does not exist is rejected by WaterDrop before that message is dispatched, so
# the rest of the batch never leaves. The dispatcher must skip the rejected entries and produce
# the ones behind them; the rejected ones stay in the daily buffer and are retried on every tick.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) do |config|
  config.scheduled_messages.group_id = "#{DT.group}-sched"
end

draw_routes do
  scheduled_messages(DT.topics[0])

  # 1-partition target topic: partition 7 used by the bad schedules below does not exist
  topic DT.topics[1] do
    active(false)
    config(partitions: 1)
  end
end

# Warm up the target topic so its metadata is available before dispatch starts
Karafka.producer.produce_sync(topic: DT.topics[1], payload: "warm", key: "warm")

now = Time.now.to_i

# One bad schedule is the oldest, so it is always first in the dispatch batch, and the other one
# is between the good ones
schedules = [[{ topic: DT.topics[1], key: "bad", payload: "x", partition: 7 }, now - 10]]

Array.new(3) do |i|
  schedules << [{ topic: DT.topics[1], key: "good#{i}", payload: "g" }, now - 5 + i]
end

schedules << [{ topic: DT.topics[1], key: "bad2", payload: "x", partition: 7 }, now - 4]

Karafka.producer.produce_many_sync(
  schedules.map do |message, epoch|
    Karafka::Pro::ScheduledMessages.schedule(
      message: message,
      epoch: epoch,
      envelope: { topic: DT.topics[0], partition: 0 }
    )
  end
)

start_karafka_and_wait_until do
  keys = Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:key)
  %w[good0 good1 good2].all? { |key| keys.include?(key) }
end

keys = Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:key)

assert_equal(
  %w[good0 good1 good2 warm],
  keys.sort,
  "the undeliverable schedules blocked the ones behind them"
)
