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

# Schedules with envelope headers missing any of the schedule headers should be rejected before
# they reach Kafka, while a schedule with complete envelope headers should be dispatched

setup_karafka { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

class TrackConsumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:payloads] << message.raw_payload }
  end
end

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    consumer TrackConsumer
  end
end

epoch = Time.now.to_i + 5
envelope = { topic: DT.topics[0], partition: 0 }

complete = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], payload: "complete" },
  epoch: epoch,
  envelope: envelope
)

%w[
  schedule_schema_version
  schedule_target_epoch
  schedule_source_type
  schedule_target_topic
].each do |missing|
  proxy = Karafka::Pro::ScheduledMessages.schedule(
    message: { topic: DT.topics[1], payload: missing },
    epoch: epoch,
    envelope: envelope.merge(headers: complete[:headers].except(missing))
  )

  Karafka.producer.produce_sync(proxy)
rescue Karafka::Errors::InvalidConfigurationError => e
  assert e.is_a?(Karafka::Errors::InvalidArgumentError)
  DT[:rejected] << missing if e.message.include?("headers")
end

proxy = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], payload: "complete" },
  epoch: epoch,
  envelope: envelope.merge(headers: complete[:headers])
)

Karafka.producer.produce_sync(proxy)

start_karafka_and_wait_until do
  DT[:payloads].include?("complete")
end

assert_equal 4, DT[:rejected].size
assert_equal ["complete"], DT[:payloads]
