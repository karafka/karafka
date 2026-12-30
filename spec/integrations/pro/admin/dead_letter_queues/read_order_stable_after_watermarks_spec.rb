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

# Guards the order of the copy's offset reads: the last stable offset must be read after the high
# watermarks. This spec produces messages right before the high watermark read. A copy that starts
# among them copies them; if the last stable offset were read first it would sit below that start,
# the copy would drop the range, and it would return 0.

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 2, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

dlq = DT.topics[0]
target = DT.topics[1]

# 10 plain messages on partition 1. Its high watermark and last stable offset are both 10 before
# the copy.
produce_many(dlq, Array.new(10) { |i| i.to_s }, partition: 1)

# Produces 10 more messages right before the high watermark read, so both the watermark and the last
# stable offset the copy reads include them. Guarded so it fires once.
DT[:produced] = false

Karafka::Admin::Topics.prepend(
  Module.new do
    def read_watermark_offsets(name_or_hash, partition = nil)
      unless DT[:produced]
        DT[:produced] = true
        produce_many(DT.topics[0], Array.new(10) { |i| "late-#{i}" }, partition: 1)
      end

      super
    end
  end
)

# Start at 12 with no end offset. The copy reads the high watermark (20) first, so it copies offsets
# 12 to 19. If the last stable offset were read before the watermarks, it would be 10, below the
# start, and the copy would drop the range and return 0.
copied = Karafka::Pro::Admin::DeadLetterQueues.copy(
  dlq, target_topic_name: target, partitions: [1], start_offset: 12
)

payloads = Karafka::Admin.read_topic(target, 0, 100, 0).map(&:raw_payload)

assert_equal true, DT[:produced]
assert_equal 8, copied
assert_equal %w[late-2 late-3 late-4 late-5 late-6 late-7 late-8 late-9], payloads
