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

# An error raised in the idle job should be reported as `consumer.idle.error` (not as the
# `worker.process.error` catch-all) and the partition should keep consuming afterwards

setup_karafka(allow_errors: %w[consumer.idle.error])

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event
end

# Removes the initial messages so they reach the idle job and fails once in the idle job flow
class SkipInitialFilter < Karafka::Pro::Processing::ConsumerGroups::Filters::Base
  def apply!(messages)
    @applied = false
    @cursor = nil

    messages.delete_if do |message|
      next false if message.offset >= 5

      @applied = true
      @cursor = message

      true
    end
  end

  def mark_as_consumed?
    return false if DT.key?(:raised)

    DT[:raised] = true

    raise StandardError, "idle failure"
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    filter(->(*) { SkipInitialFilter.new })
  end
end

produce_many(DT.topic, DT.uuids(5))

start_karafka_and_wait_until do
  if !DT[:errors].empty? && !DT.key?(:produced)
    produce_many(DT.topic, DT.uuids(5))
    DT[:produced] = true
  end

  DT[:consumed].size >= 5
end

error = DT[:errors].first

assert_equal 1, DT[:errors].size
assert_equal "consumer.idle.error", error[:type]
assert_equal "idle failure", error[:error].message
assert error[:caller].is_a?(Consumer)
assert_equal (5..9).to_a, DT[:consumed]
