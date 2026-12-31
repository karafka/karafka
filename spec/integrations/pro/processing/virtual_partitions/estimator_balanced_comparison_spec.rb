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

# The Virtual Partitions estimator should compare the consistent distribution with the balanced one
# by default. With `balanced_comparison: false` it should report no balanced speedup and keep all
# the other results the same, also when the partitioner uses the payload

setup_karafka

draw_topics do
  topic DT.topics[0] do
    partitions 2
  end
end

draw_routes do
  topic DT.topics[0] do
    active false
  end
end

# With a concurrency of 5 the default reducer puts "a" and "f" in one virtual partition
produce_many(DT.topics[0], Array.new(30) { |i| %w[a f][i % 2] }, partition: 0)
produce_many(DT.topics[0], Array.new(25) { |i| %w[a b][i % 2] }, partition: 1)

def estimate(**settings)
  Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Estimator.new(
    concurrency: 5,
    batch_size: 10,
    partitioner: ->(message) { message.raw_payload },
    **settings
  ).call(DT.topics[0])
end

compared = estimate
skipped = estimate(balanced_comparison: false)

assert_equal 1.0, compared[:partitions][0][:avg_speedup]
assert_equal 2.0, compared[:partitions][0][:avg_balanced_speedup]
assert_equal 30, compared[:partitions][0][:messages]
assert_equal 25, compared[:partitions][1][:messages]

assert_equal [nil, nil], skipped[:partitions].values.map { |stats| stats[:avg_balanced_speedup] }
assert skipped[:summary].key?(:avg_balanced_speedup)
assert_equal compared[:summary].merge(avg_balanced_speedup: nil), skipped[:summary]
assert_equal compared[:settings], skipped[:settings]
