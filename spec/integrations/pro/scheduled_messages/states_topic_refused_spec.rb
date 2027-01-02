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

# Scheduling to or cancelling on the states topic must be refused with a validation error,
# because the states topic is never consumed, so such messages would never dispatch. Scheduling
# to the messages topic itself must still work.

setup_karafka { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

draw_routes do
  scheduled_messages(DT.topics[0])
end

states_topic = "#{DT.topics[0]}_states"

expected_errors = {
  "scheduled_messages.message.topic":
    "the envelope topic must be the messages topic, not the states topic"
}

message = {
  topic: DT.topics[1],
  key: "key",
  payload: "payload"
}

schedule_guarded = false
schedule_error = nil

begin
  Karafka::Pro::ScheduledMessages.schedule(
    message: message,
    epoch: Time.now.to_i + 60,
    envelope: { topic: states_topic }
  )
rescue Karafka::Errors::InvalidArgumentError => e
  schedule_guarded = true
  schedule_error = e
end

assert schedule_guarded
assert_equal(expected_errors.to_s, schedule_error.message)

cancel_guarded = false
cancel_error = nil

begin
  Karafka::Pro::ScheduledMessages.cancel(
    key: "key",
    envelope: { topic: states_topic }
  )
rescue Karafka::Errors::InvalidArgumentError => e
  cancel_guarded = true
  cancel_error = e
end

assert cancel_guarded
assert_equal(expected_errors.to_s, cancel_error.message)

proxy = Karafka::Pro::ScheduledMessages.schedule(
  message: message,
  epoch: Time.now.to_i + 60,
  envelope: { topic: DT.topics[0] }
)

assert_equal DT.topics[0], proxy[:topic]
assert_equal "payload", proxy[:payload]
