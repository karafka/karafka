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

# The copy must read the last stable offset after the high watermarks. On a busy topic the high
# watermark grows while the copy runs. If the last stable offset were read first and the high
# watermark after it, a start between the two would be dropped even though its messages are
# readable. This spec produces messages right before the last stable offset read, so they land
# after the high watermark the copy already read, and checks the copy stays bounded by that
# watermark. It fails when the last stable offset is read before the watermarks.

setup_karafka

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

dlq = DT.topics[0]
target = DT.topics[1]

# 10 plain messages. The high watermark and the last stable offset are both 10 before the copy.
produce_many(dlq, Array.new(10) { |i| i.to_s }, partition: 0)

# Produces 10 more messages right before the last stable offset read, so they land after the high
# watermark the copy reads first. The copy uses an integer start, so the only read_partition_offsets
# call it makes is the last stable offset read, and it is the only one that passes an isolation
# level.
DT[:produced] = false

Karafka::Admin::Topics.prepend(
  Module.new do
    def read_partition_offsets(topic_partition_offsets, isolation_level: nil)
      unless isolation_level.nil? || DT[:produced]
        DT[:produced] = true
        produce_many(DT.topics[0], Array.new(10) { |i| "late-#{i}" }, partition: 0)
      end

      super
    end
  end
)

# Start at 5 with no end offset. The copy reads the high watermark (10) first, so it copies offsets
# 5 to 9. The 10 messages produced during the last stable offset read are past that watermark, so
# they are not copied. If the last stable offset were read before the watermarks, the high watermark
# would be 20 and the copy would return 15 instead.
copied = Karafka::Pro::Admin::DeadLetterQueues.copy(
  dlq, target_topic_name: target, partitions: [0], start_offset: 5
)

assert_equal true, DT[:produced]
assert_equal 5, copied
