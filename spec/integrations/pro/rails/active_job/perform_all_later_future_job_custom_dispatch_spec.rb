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
# a job running right away, and must not run either future job before its scheduled time

setup_karafka
setup_active_job

draw_routes do
  active_job_topic DT.topics[0]
  active_job_topic DT.topics[1]
  scheduled_messages(DT.topics[2])
end

WAIT = 5
# Whole-second target: the Scheduled Messages proxy dispatches on whole-second epochs, so a
# fractional target could run up to a second before its time
RUN_AT = Time.at(Time.now.to_i + WAIT)

# A producer of its own, not a variant, so we can tell from the WaterDrop events which producer
# each envelope went through
OWN_PRODUCER = WaterDrop::Producer.new do |config|
  config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
end

# Record every schedule envelope the moment it leaves a producer: which producer it used, which
# dispatch method sent it and which job it carries
{ default: Karafka.producer, own: OWN_PRODUCER }.each do |name, producer|
  %w[messages.produced_async messages.produced_sync].each do |event_name|
    producer.monitor.subscribe(event_name) do |event|
      event[:messages].each do |message|
        next unless message[:topic] == DT.topics[2]
        next unless message[:headers]["schedule_source_type"] == "schedule"

        DT[:dispatches] << [name, event_name, message[:headers]["schedule_target_topic"]]
      end
    end
  end
end

class DefaultJob < ActiveJob::Base
  queue_as DT.topics[0]

  karafka_options(scheduled_messages_topic: DT.topics[2])

  def perform(value)
    DT[:default] << [value, Time.now]
  end
end

class CustomJob < ActiveJob::Base
  queue_as DT.topics[1]

  karafka_options(
    dispatch_many_method: :produce_many_sync,
    scheduled_messages_topic: DT.topics[2],
    producer: ->(_job) { OWN_PRODUCER }
  )

  def perform(value)
    DT[:custom] << [value, Time.now]
  end
end

ActiveJob.perform_all_later(
  DefaultJob.new(1).set(wait_until: RUN_AT),
  CustomJob.new(2).set(wait_until: RUN_AT)
)

# Each envelope must leave through the producer and the dispatch method of its own job
assert_equal(
  [
    [:default, "messages.produced_async", DT.topics[0]],
    [:own, "messages.produced_sync", DT.topics[1]]
  ],
  DT[:dispatches]
)

start_karafka_and_wait_until do
  DT[:default].size >= 1 && DT[:custom].size >= 1
end

assert_equal [1], DT[:default].map(&:first)
assert_equal [2], DT[:custom].map(&:first)
assert DT[:default][0].last >= RUN_AT
assert DT[:custom][0].last >= RUN_AT

partitions = Karafka::Admin.topic_info(DT.topics[2])[:partition_count]
schedules = (0...partitions).flat_map do |partition|
  Karafka::Admin.read_topic(DT.topics[2], partition, 10) || []
end.select { |message| message.headers["schedule_source_type"] == "schedule" }

assert_equal 2, schedules.size

epochs = schedules.map do |message|
  [message.headers["schedule_target_topic"], message.headers["schedule_target_epoch"].to_i]
end.to_h

assert_equal [DT.topics[0], DT.topics[1]].sort, epochs.keys.sort
assert epochs.values.all? { |epoch| epoch == RUN_AT.to_i }

OWN_PRODUCER.close
