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

# Karafka parallel segments collapse with --groups should collapse into the origin consumer
# group when its id contains the default merge_key and another routed group id is its prefix

setup_karafka

origin = "#{DT.group}-parallel-svc"
segments = ["#{origin}-parallel-0", "#{origin}-parallel-1"]
other_segments = ["#{DT.group}-parallel-0", "#{DT.group}-parallel-1"]

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  consumer_group origin do
    parallel_segments(
      count: 2,
      partitioner: ->(msg) { msg.key }
    )

    topic DT.topic do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end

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

produce_many(DT.topic, DT.uuids(10))

segments.each do |segment|
  Karafka::Admin.seek_consumer_group(segment, { DT.topic => { 0 => 1, 1 => 2 } })
end

other_segments.each do |segment|
  Karafka::Admin.seek_consumer_group(segment, { DT.topic => { 0 => 4, 1 => 6 } })
end

ARGV[0] = "parallel_segments"
ARGV[1] = "collapse"
ARGV[2] = "--groups"
ARGV[3] = origin

results = capture_stdout do
  Karafka::Cli.start
end

assert results.include?("Collapse completed")
assert results.include?("successfully")

# Verify only the requested group was collapsed into its full origin group name
offsets = Karafka::Admin.read_lags_with_offsets({ origin => [DT.topic] })
assert_equal 1, offsets[origin][DT.topic][0][:offset]
assert_equal 2, offsets[origin][DT.topic][1][:offset]

# Verify the other group was left without offsets
offsets = Karafka::Admin.read_lags_with_offsets({ DT.group => [DT.topic] })
assert_equal(-1, offsets[DT.group][DT.topic][0][:offset])
assert_equal(-1, offsets[DT.group][DT.topic][1][:offset])
