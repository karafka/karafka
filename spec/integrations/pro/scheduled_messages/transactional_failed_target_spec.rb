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

# With a transactional producer the target and its tombstone share a transaction, so a failed
# target aborts the tombstone with it and the whole schedule is retried once the failure cause
# is removed. Exactly one target and one tombstone must exist afterwards, and the retry must
# still go through in the same run.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) do |config|
  config.scheduled_messages.group_id = "#{DT.group}-sched"
  config.kafka[:"transactional.id"] = SecureRandom.uuid
end

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    active(false)
    config(partitions: 1, "max.message.bytes": "1000")
  end
end

Karafka.producer.monitor.subscribe("error.occurred") do |event|
  DT[:produce_errors] << event[:type] if event[:type] == "messages.produce_many_sync"
end

proxy = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], key: "big", payload: "b" * 5_000 },
  epoch: Time.now.to_i,
  envelope: { topic: DT.topics[0], partition: 0 }
)

Karafka.producer.produce_many_sync([proxy])

start_karafka_and_wait_until(sleep: 1) do
  # After the first failure aborts the transaction, remove the cause so the retry can commit
  if DT[:produce_errors].size >= 1 && !DT.key?(:raised)
    DT[:raised] = true
    resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.topics[1])
    resource.set("max.message.bytes", 100_000)
    Karafka::Admin::Configs.alter(resource)
    # Wait because it can take a bit of time for topic to update config setup in kafka
    sleep(5)
  end

  Karafka::Admin.read_topic(DT.topics[1], 0, 10).any?
end

assert_equal 1, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
tombstones = Karafka::Admin.read_topic(DT.topics[0], 0, 100)
assert_equal(
  1,
  tombstones.count { |message| message.headers["schedule_source_type"] == "tombstone" }
)
