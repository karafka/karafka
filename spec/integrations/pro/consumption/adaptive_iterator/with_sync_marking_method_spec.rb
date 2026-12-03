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

# With `marking_method: :mark_as_consumed!`, the iterator should commit each yielded message
# synchronously after it was yielded, also when it seeks back because the safety margin was reached

setup_karafka do |config|
  config.concurrency = 1
  config.max_messages = 100
  config.kafka[:"max.poll.interval.ms"] = 10_000
  config.kafka[:"session.timeout.ms"] = 10_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    yielded = 0

    each do |message|
      sleep(1)
      DT[:offsets] << message.offset
      yielded += 1
    end

    DT[:seeks_back] << messages.last.offset if yielded < messages.size
  end
end

# Strategies are included into the consumer singleton class, so we track marking on the strategy
module MarkingTracker
  def mark_as_consumed!(message, *)
    result = super

    group_id = topic.consumer_group.id
    DT[:marked] << message.offset
    DT[:marked_after_yield] << (DT[:offsets].last == message.offset)
    DT[:committed] << Karafka::Admin
      .read_committed_offsets([group_id])
      .fetch(group_id)
      .fetch(topic.name)
      .fetch(0)

    result
  end
end

Karafka::Pro::Processing::ConsumerGroups::Strategies::Default.prepend(MarkingTracker)

draw_routes do
  topic DT.topic do
    consumer Consumer
    adaptive_iterator(
      active: true,
      safety_margin: 20,
      marking_method: :mark_as_consumed!
    )
  end
end

produce_many(DT.topic, DT.uuids(20))

start_karafka_and_wait_until do
  DT[:marked].size >= 20
end

assert_equal (0..19).to_a, DT[:offsets]
assert_equal DT[:offsets], DT[:marked]
assert DT[:marked_after_yield].all?
assert_equal DT[:marked].map(&:succ), DT[:committed]
assert !DT[:seeks_back].empty?
assert_equal 20, fetch_next_offset
