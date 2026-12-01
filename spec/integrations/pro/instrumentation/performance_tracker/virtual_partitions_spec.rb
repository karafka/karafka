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

# Virtual Partitions consume jobs of one partition run on many workers at once and all of them
# record processing times of the same partition, while the listener reads them when scheduling.
# No error may be raised and the samples must stay readable.
# Offsets are collected under a lock: the workers append to one shared Array, which is not safe
# without it on JRuby.

setup_karafka do |config|
  config.concurrency = 10
  config.max_messages = 1_000
end

MUTEX = Mutex.new

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:sg_id] = topic.subscription_group.id

    offsets = messages.map(&:offset)
    MUTEX.synchronize { DT[:offsets].concat(offsets) }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    virtual_partitions(
      partitioner: ->(message) { message.raw_payload },
      max_partitions: 10
    )
  end
end

20.times { produce_many(DT.topic, DT.uuids(1_000)) }

start_karafka_and_wait_until do
  next false unless MUTEX.synchronize { DT[:offsets].size } >= 20_000

  DT[:p95] = Karafka::Pro::Instrumentation::PerformanceTracker
    .instance
    .processing_time_p95(DT[:sg_id], DT.topic, 0)

  true
end

assert_equal (0...20_000).to_a, DT[:offsets].sort
assert DT[:p95].is_a?(Numeric)
