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

# When the Rails executor (or any `worker_job_call_wrapper`) raises around the call of an idle
# job, the messages held back by the `delay_by` filter must still be consumed. The fault runs on
# partition 1 only, so partition 0 proves the release is per-partition and the first batch makes
# sure the lost offset is not 0

class Wrapper
  def wrap
    job = Thread.current[:karafka_job]

    if job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Idle) &&
        job.executor.partition == 1 &&
        DT[:failed].empty? &&
        DT[0].any? &&
        DT[1].any?
      DT[:failed] << true

      raise "to_run error"
    end

    yield
  end
end

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.internal.processing.worker_job_call_wrapper = Wrapper.new
end

Karafka.monitor.subscribe("worker.process") do |event|
  Thread.current[:karafka_job] = event[:job]
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[partition] << message.offset }
  end
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
    delay_by(2_000)
  end
end

produce_many(DT.topic, DT.uuids(2), partition: 0)
produce_many(DT.topic, DT.uuids(2), partition: 1)

start_karafka_and_wait_until do
  # The second batch is the one the filter holds back when the idle job of partition 1 fails
  if DT[0].size == 2 && DT[1].size == 2 && !DT.key?(:second)
    DT[:second] = true
    produce_many(DT.topic, DT.uuids(1), partition: 0)
    produce_many(DT.topic, DT.uuids(1), partition: 1)
  end

  # Without the release, this batch is fetched past the held message and commits over it
  if DT[:failed].any? && !DT.key?(:third)
    DT[:third] = true
    produce_many(DT.topic, DT.uuids(1), partition: 0)
    produce_many(DT.topic, DT.uuids(1), partition: 1)
  end

  DT[0].include?(3) && DT[1].include?(3)
end

assert_equal [true], DT[:failed]
assert_equal [0, 1, 2, 3], DT[0].uniq.sort
assert_equal [0, 1, 2, 3], DT[1].uniq.sort

lags = Karafka::Admin.read_lags_with_offsets.fetch(Karafka::App.routes.first.id).fetch(DT.topic)
assert_equal 4, lags[1][:offset]
