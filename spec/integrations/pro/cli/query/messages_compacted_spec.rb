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

# karafka query messages on a compacted topic should return fewer messages than requested, or none,
# while the watermarks show that the partition is not empty

setup_karafka

draw_topics do
  topic DT.topic do
    config(
      "cleanup.policy": "compact",
      "segment.ms": 100,
      "min.cleanable.dirty.ratio": 0.01
    )
  end
end

def query(*args)
  karafka_query("messages", "--topic_name", DT.topic, "--partition", "0", *args).first
end

def offsets(result)
  result["data"].map { |row| row["offset"] }
end

# Only the newest "b" (offset 8) stays after the compaction
produce(DT.topic, "1", key: "a")
8.times { |i| produce(DT.topic, i.to_s, key: "b") }

# The active segment is never compacted, so we roll it
sleep(1)
produce(DT.topic, "1", key: "c")

deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120

until offsets(query("--start_offset", "0", "--count", "10")) == [0, 8, 9]
  if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    puts "Topic was not compacted"
    exit(1)
  end

  sleep(1)
end

newest = query("--count", "3")

assert_equal [8, 9], offsets(newest)
assert_equal [0, 10], newest["meta"].values_at("low_watermark", "high_watermark")

gap = query("--start_offset", "1", "--count", "3")

assert_equal true, gap["ok"]
assert_equal [], offsets(gap)
assert_equal [0, 10], gap["meta"].values_at("low_watermark", "high_watermark")
