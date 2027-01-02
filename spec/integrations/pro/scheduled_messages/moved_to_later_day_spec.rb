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

# When an already loaded schedule is moved to a later day (same key, new epoch), the old message
# should not go out and the new one should go out on its day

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
# We give the consumer enough time to load the schedule and to consume its update
TODAY_EPOCH = STARTED_AT + 15
DAY_ENDS_AT = TODAY_EPOCH + 5
LATER_DAY_EPOCH = DAY_ENDS_AT + 1

# We patch it so the day ends during the spec, regardless of when the spec runs
module Karafka
  module Pro
    module ScheduledMessages
      class Day
        def initialize
          @created_at = Time.now.to_i

          if @created_at <= DAY_ENDS_AT
            @starts_at = DAY_ENDS_AT - 86_399
            @ends_at = DAY_ENDS_AT
          else
            @starts_at = DAY_ENDS_AT + 1
            @ends_at = DAY_ENDS_AT + 86_400
          end
        end
      end
    end
  end
end

def schedule(key, payload, epoch)
  Karafka.producer.produce_sync(
    Karafka::Pro::ScheduledMessages.schedule(
      message: { topic: DT.topics[1], payload: payload },
      epoch: epoch,
      envelope: { topic: DT.topics[0], partition: 0, key: key }
    )
  )
end

schedule("moved", "old", TODAY_EPOCH)
schedule("today", "today", TODAY_EPOCH)

Karafka.monitor.subscribe("consumer.ticked") do |event|
  consumer = event[:caller]

  next unless consumer.partition.zero?
  next unless consumer.tags.to_a.include?("loaded")

  DT[:loaded] << true
end

start_karafka_and_wait_until do
  if !DT[:loaded].empty? && !@moved
    @moved = true

    schedule("moved", "new", LATER_DAY_EPOCH)
    schedule("later", "later", LATER_DAY_EPOCH + 1)
  end

  DT[:payloads].include?("later")
end

# "today" and "later" prove, that dispatching was running on both days
assert_equal %w[today new later], DT[:payloads]

tombstones = Karafka::Admin.read_topic(DT.topics[0], 0, 100).select do |message|
  message.key == "moved" && message.headers["schedule_source_type"] == "tombstone"
end

# Only the new schedule (offset 2) was dispatched, so only it should have a tombstone
assert_equal %w[2], tombstones.map { |message| message.headers["schedule_source_offset"] }
