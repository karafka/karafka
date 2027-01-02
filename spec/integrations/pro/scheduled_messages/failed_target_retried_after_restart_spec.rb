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

# With a non-transactional producer, a schedule whose target delivery fails must not be lost when
# its tombstone still reaches Kafka. A tombstone produced before the target is confirmed delivered
# deletes the schedule on the next reload, so the message is never dispatched even after the
# failure cause is removed. The tombstone may only go out once its target is confirmed.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) do |config|
  config.scheduled_messages.group_id = "#{DT.group}-sched"
end

draw_routes do
  scheduled_messages(DT.topics[0])

  # 1-partition target topic with a size limit that rejects the scheduled payload below
  topic DT.topics[1] do
    active(false)
    config(partitions: 1, "max.message.bytes": "1000")
  end
end

# The oversized target fails delivery on the producer side. WaterDrop reports it there, not on
# the Karafka monitor, so watch the producer monitor to know the first dispatch attempt is over.
Karafka.producer.monitor.subscribe("error.occurred") do |event|
  DT[:produce_errors] << event[:type] if event[:type] == "messages.produce_many_sync"
end

big = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], key: "big", payload: "b" * 5_000 },
  epoch: Time.now.to_i,
  envelope: { topic: DT.topics[0], partition: 0 }
)

Karafka.producer.produce_many_sync([big])

# Run 1: dispatch of the oversized target fails every tick until this process stops
start_karafka_and_wait_until(reset_status: true) do
  DT[:produce_errors].size >= 1
end

# Re-setup so we get a fresh producer (the previous one was closed on shutdown)
setup_karafka { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }
# The scheduled messages dispatcher still points at the closed producer, re-bind it
Karafka::App.config.scheduled_messages.producer = Karafka.producer

# Remove the failure cause so a retry of the failed schedule can succeed
resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.topics[1])
resource.set("max.message.bytes", 100_000)
Karafka::Admin::Configs.alter(resource)
# Wait because it can take a bit of time for topic to update config setup in kafka
sleep(5)

control = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], key: "control", payload: "control" },
  epoch: Time.now.to_i,
  envelope: { topic: DT.topics[0], partition: 0 }
)

Karafka.producer.produce_many_sync([control])

# Run 2: reload from the topic. The control message proves dispatch works again; the failed
# schedule must have survived the reload and be retried.
start_karafka_and_wait_until(sleep: 1) do
  Karafka::Admin.read_topic(DT.topics[1], 0, 100).any? { |message| message.key == "control" }
end

keys = Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:key)

assert_equal(
  %w[big control],
  keys.sort,
  "the failed schedule was lost: its tombstone reached Kafka without its message"
)
