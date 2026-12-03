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

# When all the polled messages are filtered out, Karafka should run the idle job and instrument it
# with the `consumer.idle` event, after the `consumer.before_schedule_idle` one

setup_karafka

Karafka.monitor.subscribe("consumer.before_schedule_idle") do
  DT[:events] << :before_schedule_idle
end

Karafka.monitor.subscribe("consumer.idle") do |event|
  DT[:events] << :idle
  DT[:idle] << event
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << true
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    delay_by(60_000)
  end
end

produce_many(DT.topic, DT.uuids(5))

start_karafka_and_wait_until do
  !DT[:idle].empty?
end

event = DT[:idle].first

assert DT[:consumed].empty?
assert_equal %i[before_schedule_idle idle], DT[:events].first(2)
assert event[:caller].is_a?(Consumer)
assert_equal DT.topic, event[:caller].topic.name
assert_equal 0, event[:caller].partition
assert event[:caller].messages.empty?
assert event[:time].is_a?(Numeric)
