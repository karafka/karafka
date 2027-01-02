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

# When `#wrap` raises after the `yield`, rescues it and yields again, none of the virtual partitions
# should be consumed for the second time

setup_karafka do |config|
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
    DT[:collapsed] << collapsed?
  end

  def wrap(action)
    return yield unless action == :consume

    begin
      yield

      raise "producer return failed"
    rescue
      yield
    end
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    filter FlowStabilizer
    virtual_partitions(partitioner: ->(message) { message.raw_payload })
  end
end

produce_many(DT.topic, Array.new(100) { |i| (i % 5).to_s })

start_karafka_and_wait_until do
  DT[:consumed].uniq.size >= 100
end

assert_equal (0..99).to_a, DT[:consumed].sort
assert_equal [false], DT[:collapsed].uniq
assert_equal 100, fetch_next_offset
