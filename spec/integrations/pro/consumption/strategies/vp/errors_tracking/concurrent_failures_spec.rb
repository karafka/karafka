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


# When many virtual partitions fail at the same time, the collapsed run should see every one of
# their errors in the errors tracker

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.concurrency = 10
end

E1 = Class.new(StandardError)
E2 = Class.new(StandardError)

ARRIVED = Queue.new
GO = Queue.new
FAILED = Queue.new

class Consumer < Karafka::BaseConsumer
  def consume
    if collapsed?
      DT[:collapsed] << [errors_tracker.size, errors_tracker.counts.values.sum]
      return
    end

    return unless DT[:collapsed].empty?

    # Release all the virtual partitions at once, so they fail at the same time
    ARRIVED << true
    10.times { GO << true } if ARRIVED.size == 10
    GO.pop(timeout: 10)

    FAILED << true
    raise FAILED.size.even? ? E1 : E2
  end
end

DT[:iterator] = (0..9).cycle

draw_routes do
  topic DT.topic do
    consumer Consumer
    virtual_partitions(
      partitioner: ->(_msg) { DT[:iterator].next }
    )
    filter FlowStabilizer
  end
end

produce_many(DT.topic, DT.uuids(500))

start_karafka_and_wait_until do
  DT[:collapsed].size >= 1
end

assert FAILED.size > 1
assert_equal [FAILED.size, FAILED.size], DT[:collapsed].first
