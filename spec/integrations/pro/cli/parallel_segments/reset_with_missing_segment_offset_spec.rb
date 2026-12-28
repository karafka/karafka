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

# Karafka parallel segments reset with --force should ignore segments without a committed offset
# and move the origin group and all segments to the lowest offset that exists

setup_karafka

segment1 = "#{DT.group}-parallel-0"
segment2 = "#{DT.group}-parallel-1"

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  consumer_group DT.group do
    parallel_segments(
      count: 2,
      partitioner: ->(msg) { msg.key }
    )
    topic DT.topic do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end
end

produce_many(DT.topic, DT.uuids(30))

# Origin and segment1 have offsets. segment2 has none, as if it had just been added by raising count.
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 3, 1 => 3 } })
Karafka::Admin.seek_consumer_group(segment1, { DT.topic => { 0 => 15, 1 => 15 } })

ARGV[0] = "parallel_segments"
ARGV[1] = "reset"
ARGV[2] = "--force"

results = capture_stdout do
  Karafka::Cli.start
end

assert results.include?("Collapse completed")
assert results.include?("Distribution completed")

origin = Karafka::Admin.read_lags_with_offsets({ DT.group => [DT.topic] })
assert_equal 15, origin[DT.group][DT.topic][0][:offset]
assert_equal 15, origin[DT.group][DT.topic][1][:offset]

segment1_offsets = Karafka::Admin.read_lags_with_offsets({ segment1 => [DT.topic] })
assert_equal 15, segment1_offsets[segment1][DT.topic][0][:offset]
assert_equal 15, segment1_offsets[segment1][DT.topic][1][:offset]

segment2_offsets = Karafka::Admin.read_lags_with_offsets({ segment2 => [DT.topic] })
assert_equal 15, segment2_offsets[segment2][DT.topic][0][:offset]
assert_equal 15, segment2_offsets[segment2][DT.topic][1][:offset]
