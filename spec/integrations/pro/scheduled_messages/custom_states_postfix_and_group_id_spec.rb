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

# Scheduled messages should run under a custom consumer group id and report their state to a
# states topic named with a custom postfix

group_id = DT.uuid

setup_karafka do |config|
  config.scheduled_messages.group_id = group_id
  config.scheduled_messages.states_postfix = "_custom_states"
end

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    active(false)
  end
end

message = {
  topic: DT.topics[1],
  key: "key",
  payload: "payload"
}

proxy = Karafka::Pro::ScheduledMessages.schedule(
  message: message,
  epoch: Time.now.to_i + 1,
  envelope: { topic: DT.topics[0], partition: 0 }
)

Karafka.producer.produce_sync(proxy)

dispatched = []
state = nil
group = nil

start_karafka_and_wait_until(sleep: 1) do
  dispatched = Karafka::Admin.read_topic(DT.topics[1], 0, 10)
  state = Karafka::Admin.read_topic("#{DT.topics[0]}_custom_states", 0, 1).first
  group = Karafka::Admin::ConsumerGroups.describe(group_id).first

  next false if dispatched.empty? || state.nil?

  group[:members].any? { |member| member[:assignment].key?(DT.topics[0]) }
end

topics_names = Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] }

assert_equal 1, dispatched.size
assert_equal "key", dispatched.first.key
assert_equal "payload", dispatched.first.raw_payload
assert_equal "loaded", state.payload[:state]
assert_equal :stable, group[:state]
assert topics_names.include?("#{DT.topics[0]}_custom_states")
assert !topics_names.include?("#{DT.topics[0]}_states")
