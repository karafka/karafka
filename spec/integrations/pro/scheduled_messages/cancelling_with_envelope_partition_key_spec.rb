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

# When a schedule envelope sets a partition_key and the message has a partition, the envelope
# partition_key needs to be kept, because the cancel with that same envelope reaches the schedules
# on that partition key. Replacing it with the message partition sends the schedules elsewhere and
# the cancel misses them, so the cancelled message would still go out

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

STARTED_AT = Time.now.to_i
# We give the consumer enough time to start working
CANCELLED_EPOCH = STARTED_AT + 15
CONTROL_EPOCH = STARTED_AT + 16

# Both schedules and the cancel use the same envelope without a key, so all of them land on the
# same scheduled messages topic partition only when the envelope partition_key is kept
cancelled = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], partition: 0, payload: "cancelled" },
  epoch: CANCELLED_EPOCH,
  envelope: { topic: DT.topics[0], partition_key: "env" }
)

Karafka.producer.produce_sync(cancelled)

Karafka.producer.produce_sync(
  Karafka::Pro::ScheduledMessages.schedule(
    message: { topic: DT.topics[1], partition: 0, payload: "control" },
    epoch: CONTROL_EPOCH,
    envelope: { topic: DT.topics[0], partition_key: "env" }
  )
)

Karafka.producer.produce_sync(
  Karafka::Pro::ScheduledMessages.cancel(
    key: cancelled[:key],
    envelope: { topic: DT.topics[0], partition_key: "env" }
  )
)

start_karafka_and_wait_until do
  DT[:payloads].include?("control")
end

assert_equal %w[control], DT[:payloads]
