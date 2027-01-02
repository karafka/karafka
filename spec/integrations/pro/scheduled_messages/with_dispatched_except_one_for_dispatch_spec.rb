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

# When there are messages for dispatch but they were already dispatched (tombstone exists),
# we should not dispatch them again. We should only dispatch the once that were not

setup_karafka { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    active(false)
  end
end

def build_message(id)
  {
    topic: DT.topics[1],
    key: "key-#{id}",
    headers: { "id" => id },
    payload: "payload-#{id}",
    partition: 0
  }
end

def build_tombstone(id)
  {
    topic: DT.topics[0],
    key: "key-#{id}",
    payload: nil,
    headers: {
      "schedule_source_type" => "tombstone",
      "schedule_schema_version" => "1.0.0"
    }
  }
end

old_messages = Array.new(10) do |i|
  build_message(i.to_s)
end

new_messages = [build_message("101")]

tombstones = Array.new(10) do |i|
  build_tombstone(i.to_s)
end

old_proxies = old_messages.map do |message|
  Karafka::Pro::ScheduledMessages.schedule(
    message: message,
    epoch: Time.now.to_i,
    envelope: {
      topic: DT.topics[0],
      key: message[:key]
    }
  )
end

new_proxies = new_messages.map.with_index do |message, i|
  Karafka::Pro::ScheduledMessages.schedule(
    message: message,
    epoch: Time.now.to_i + i + 2,
    envelope: {
      topic: DT.topics[0],
      key: message[:key]
    }
  )
end

# We force dispatch to past to simulate old messages
old_proxies.each do |proxy|
  proxy[:headers]["schedule_target_epoch"] = (Time.now.to_i - 600).to_s
end

Karafka.producer.produce_many_sync(old_proxies)
Karafka.producer.produce_many_sync(new_proxies)
Karafka.producer.produce_many_sync(tombstones)

dispatched = nil

start_karafka_and_wait_until(sleep: 1) do
  dispatched = Karafka::Admin.read_topic(DT.topics[1], 0, 100).first
end

# Only this message should be available
assert_equal "key-101", dispatched.raw_key
assert_equal "payload-101", dispatched.raw_payload
assert_equal 0, dispatched.partition

headers = dispatched.raw_headers

assert_equal "101", headers["id"]
assert_equal "1.0.0", headers["schedule_schema_version"]
assert headers.key?("schedule_target_epoch")
assert_equal "schedule", headers["schedule_source_type"]
assert_equal headers["schedule_target_topic"], DT.topics[1]
assert_equal "0", headers["schedule_target_partition"]
assert_equal "key-101", headers["schedule_target_key"]
assert_equal headers["schedule_source_topic"], DT.topic
