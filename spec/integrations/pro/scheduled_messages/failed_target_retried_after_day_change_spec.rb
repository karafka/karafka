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

# A schedule whose dispatch keeps failing must survive the day change. The reload reads the
# schedules topic from the beginning like a restart does, so the max epoch used to skip
# already-dispatched-old schedules must start over with it. Otherwise a schedule older than the
# newest tombstone of the previous day (minus the grace period) is skipped on the new day and
# only delivered after a restart.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

draw_routes do
  scheduled_messages(DT.topics[0])

  # 1-partition target topic with a size limit that rejects the oversized scheduled payload below
  topic DT.topics[1] do
    active(false)
    config(partitions: 1, "max.message.bytes": "1000")
  end
end

# Rotate the day exactly once, when the spec below sets DT[:switch]
module Karafka
  module Pro
    module ScheduledMessages
      class Day
        def ended?
          return false unless DT.key?(:switch)
          return false if DT.key?(:switched)

          DT[:switched] = Time.now
          true
        end
      end
    end
  end
end

# The oversized target fails delivery on the producer side. WaterDrop reports it there, not on
# the Karafka monitor, so watch the producer monitor to know the dispatch attempt is over.
Karafka.producer.monitor.subscribe("error.occurred") do |event|
  DT[:produce_errors] << event[:type] if event[:type] == "messages.produce_many_sync"
end

now = Time.now.to_i

# The failing schedule must end up older than the max epoch after the reload for the bug to
# show: a tombstone bumps the max epoch to its target epoch minus the grace period. The
# schedule contract rejects past epochs and waiting hours for a real dispatch is not an option,
# so a tombstone of a much later schedule is produced directly, exactly as a completed dispatch
# of that schedule would have written it.
big = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[1], key: "big", payload: "b" * 5_000 },
  epoch: now,
  envelope: { topic: DT.topics[0], partition: 0 }
)

bump = {
  topic: DT.topics[0],
  partition: 0,
  key: "bump",
  payload: nil,
  headers: {
    "schedule_schema_version" => Karafka::Pro::ScheduledMessages::SCHEMA_VERSION,
    "schedule_source_type" => "tombstone",
    "schedule_target_epoch" => (now + 5_400).to_s
  }
}

Karafka.producer.produce_many_sync([big, bump])

start_karafka_and_wait_until(sleep: 1) do
  keys = Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:key)

  # The failing schedule has errored at least once and the tombstone bumped the max epoch above
  # its epoch: rotate the day now.
  if DT[:produce_errors].size >= 1 && !DT.key?(:switch)
    DT[:switch] = true
  end

  # Let the day reload finish, then remove the failure cause so the retried schedule can land
  if DT.key?(:switched) && !DT.key?(:fixed) && Time.now - DT[:switched] > 10
    resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.topics[1])
    resource.set("max.message.bytes", 100_000)
    Karafka::Admin::Configs.alter(resource)
    DT[:fixed] = true
  end

  keys.include?("big")
end

keys = Karafka::Admin.read_topic(DT.topics[1], 0, 100).map(&:key)

assert_equal(
  ["big"],
  keys,
  "the failing schedule did not survive the day change"
)
