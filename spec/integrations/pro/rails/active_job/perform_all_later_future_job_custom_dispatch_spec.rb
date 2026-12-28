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

# Karafka should use the dispatch many method and the producer of a `perform_all_later` job
# scheduled for the future when sending its Scheduled Messages envelope, the same way it does for
# a job running right away

setup_karafka
setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
  active_job_topic DT.topics[1]
  scheduled_messages(DT.topics[2])
end

WAIT = 5
ENQUEUE_TIME = Time.now.to_i
VARIANT = Karafka.producer.with(max_wait_timeout: 10_000)

class DefaultJob < ActiveJob::Base
  queue_as DT.topics[0]

  karafka_options(scheduled_messages_topic: DT.topics[2])

  def perform(value)
    DT[:default] << value
  end
end

class CustomJob < ActiveJob::Base
  queue_as DT.topics[1]

  karafka_options(
    dispatch_many_method: :produce_many_sync,
    scheduled_messages_topic: DT.topics[2],
    producer: ->(_job) { VARIANT }
  )

  def perform(value)
    DT[:custom] << value
  end
end

ActiveJob.perform_all_later(
  DefaultJob.new(1).set(wait: WAIT.seconds),
  CustomJob.new(2).set(wait: WAIT.seconds)
)

start_karafka_and_wait_until do
  DT[:default].size >= 1 && DT[:custom].size >= 1
end

assert_equal [1], DT[:default]
assert_equal [2], DT[:custom]

partitions = Karafka::Admin.topic_info(DT.topics[2])[:partition_count]
schedules = (0...partitions).flat_map do |partition|
  Karafka::Admin.read_topic(DT.topics[2], partition, 10) || []
end.select { |message| message.headers["schedule_source_type"] == "schedule" }

assert_equal 2, schedules.size

epochs = schedules.map do |message|
  [message.headers["schedule_target_topic"], message.headers["schedule_target_epoch"].to_i]
end.to_h

assert_equal [DT.topics[0], DT.topics[1]].sort, epochs.keys.sort

assert(
  epochs.values.all? do |epoch|
    (ENQUEUE_TIME + WAIT - 1..ENQUEUE_TIME + WAIT + 1).cover?(epoch)
  end
)
