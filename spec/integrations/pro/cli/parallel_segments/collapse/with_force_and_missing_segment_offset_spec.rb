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

# Karafka parallel segments collapse with --force should ignore segments without a committed
# offset for a partition and take the lowest offset that exists on that partition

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

# segment1 has offsets on both partitions. segment2 has none on partition 0 but one on partition 1.
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 3, 1 => 3 } })
Karafka::Admin.seek_consumer_group(segment1, { DT.topic => { 0 => 15, 1 => 20 } })
Karafka::Admin.seek_consumer_group(segment2, { DT.topic => { 1 => 10 } })

ARGV[0] = "parallel_segments"
ARGV[1] = "collapse"
ARGV[2] = "--force"

results = capture_stdout do
  Karafka::Cli.start
end

assert results.include?("Collapse completed")

offsets = Karafka::Admin.read_lags_with_offsets({ DT.group => [DT.topic] })
# Partition 0: only segment1 has an offset, so its 15 is the lowest that exists
assert_equal 15, offsets[DT.group][DT.topic][0][:offset]
# Partition 1: both segments have an offset, so the lowest (10) wins
assert_equal 10, offsets[DT.group][DT.topic][1][:offset]
