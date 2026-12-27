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

# Karafka should emit `consumer.before_schedule_tick` before each `consumer.ticked`, both with the
# consumer instance of the same partition as the caller

setup_karafka do |config|
  config.max_wait_time = 200
end

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

%w[consumer.before_schedule_tick consumer.ticked].each do |event_id|
  Karafka.monitor.subscribe(event_id) do |event|
    DT[:events] << [event_id, event[:caller]]
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    periodic interval: 100
  end
end

start_karafka_and_wait_until do
  ticked = DT[:events].select { |event| event.first == "consumer.ticked" }
  ticked.count { |(_, caller)| caller.partition.zero? } >= 5 &&
    ticked.count { |(_, caller)| caller.partition == 1 } >= 5
end

callers = DT[:events].group_by(&:last)

assert_equal 2, callers.size
assert_equal [0, 1], callers.keys.map(&:partition).sort

callers.each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal DT.topic, caller.topic.name

  ids = events.map(&:first)

  assert ids.size >= 10
  assert_equal %w[consumer.before_schedule_tick consumer.ticked] * (ids.size / 2), ids
end
