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

# When the dispatch of a schedule's tombstone fails after its target was delivered, the retry
# must send only the tombstone: the target was confirmed and must not be produced a second
# time. The middleware raises once on the tombstone, after the target already landed.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    active(false)
  end
end

class TombstoneCrasher
  def call(message)
    headers = message[:headers]

    return message if headers.nil? || headers["schedule_source_type"] != "tombstone"
    return message if DT.key?(:crashed)

    DT[:crashed] = true
    raise
  end
end

Karafka.producer.middleware.append(TombstoneCrasher.new)

proxy = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], key: "one", payload: "payload" },
  epoch: Time.now.to_i,
  envelope: { topic: DT.topics[0], partition: 0 }
)

Karafka.producer.produce_many_sync([proxy])

start_karafka_and_wait_until(sleep: 1) do
  targets = Karafka::Admin.read_topic(DT.topics[1], 0, 10)
  tombstones = Karafka::Admin.read_topic(DT.topics[0], 0, 100)

  targets.size >= 1 &&
    tombstones.count { |message| message.headers["schedule_source_type"] == "tombstone" } >= 1
end

# A few more ticks to let any duplicate show up
sleep(4)

assert_equal 1, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
tombstones = Karafka::Admin.read_topic(DT.topics[0], 0, 100)
assert_equal(
  1,
  tombstones.count { |message| message.headers["schedule_source_type"] == "tombstone" }
)
