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

describe_current do
  let(:config) do
    stub(
      partitioner: partitioner,
      reducer: reducer,
      max_partitions: max_partitions
    ).responds_like_instance_of(Karafka::Pro::Routing::Features::ConsumerGroups::VirtualPartitions::Config)
  end

  let(:partitioner) { ->(msg) { msg.raw_key } }
  let(:reducer) { ->(key) { key % 3 } }
  let(:max_partitions) { 3 }

  let(:distributor) { described_class.new(config) }

  describe "#call" do
    let(:messages) do
      [
        build(:messages_message, raw_key: "a", offset: 1),
        build(:messages_message, raw_key: "a", offset: 2),
        build(:messages_message, raw_key: "a", offset: 4),
        build(:messages_message, raw_key: "b", offset: 5),
        build(:messages_message, raw_key: "b", offset: 6),
        build(:messages_message, raw_key: "c", offset: 7),
        build(:messages_message, raw_key: "a", offset: 3)
      ]
    end

    it "distributes messages across workers based on load" do
      result = distributor.call(messages)

      assert_kind_of Hash, result
      assert_equal [0, 1, 2], result.keys
      assert_equal 4, result[0].size
      assert_equal 2, result[1].size
      assert_equal 1, result[2].size
    end

    it "sorts messages within each group by offset" do
      result = distributor.call(messages)

      assert_equal [1, 2, 3, 4], result[0].map(&:offset)
      assert_equal [5, 6], result[1].map(&:offset)
    end

    context "when there are fewer messages than max_partitions" do
      let(:max_partitions) { 2 }

      it "only creates necessary workers" do
        result = distributor.call(messages)
        assert_equal [0, 1], result.keys
      end
    end

    context "when there are more groups than max_partitions" do
      let(:messages) do
        [
          build(:messages_message, raw_key: "a", offset: 1),
          build(:messages_message, raw_key: "a", offset: 2),
          build(:messages_message, raw_key: "b", offset: 3),
          build(:messages_message, raw_key: "c", offset: 4),
          build(:messages_message, raw_key: "d", offset: 5),
          build(:messages_message, raw_key: "e", offset: 6)
        ]
      end

      it "distributes groups across available workers" do
        result = distributor.call(messages)

        assert_equal [0, 1, 2], result.keys
        assert_equal [2, 2, 2], result.values.map(&:size)
      end
    end
  end
end
