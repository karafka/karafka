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

# Karafka should dispatch a `perform_all_later` job scheduled for the future via Scheduled
# Messages while dispatching the rest of the batch right away, and must not run the future job
# before its scheduled time

setup_karafka
setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
  scheduled_messages(DT.topics[1])
end

WAIT = 5
# Whole-second target: the Scheduled Messages proxy dispatches on whole-second epochs, so a
# fractional target could run up to a second before its time
RUN_AT = Time.at(Time.now.to_i + WAIT)

class Job < ActiveJob::Base
  queue_as DT.topics[0]

  karafka_options(
    dispatch_method: :produce_sync,
    dispatch_many_method: :produce_many_sync,
    scheduled_messages_topic: DT.topics[1]
  )

  def perform(value)
    DT[:runs] << [value, Time.now]
  end
end

ActiveJob.perform_all_later(
  Job.new(1),
  Job.new(2).set(wait_until: RUN_AT)
)

start_karafka_and_wait_until do
  DT[:runs].size >= 2
end

assert_equal [1, 2], DT[:runs].map(&:first)
assert DT[:runs].find { |value, _| value == 2 }.last >= RUN_AT

partitions = Karafka::Admin.topic_info(DT.topics[1])[:partition_count]
schedules = (0...partitions).flat_map do |partition|
  Karafka::Admin.read_topic(DT.topics[1], partition, 10) || []
end.select { |message| message.headers["schedule_source_type"] == "schedule" }

assert_equal 1, schedules.size
assert_equal DT.topics[0], schedules[0].headers["schedule_target_topic"]
assert_equal RUN_AT.to_i, schedules[0].headers["schedule_target_epoch"].to_i
