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
  let(:consumer_group) { consumer_group_class.new }

  let(:consumer_group_class) do
    Class.new do
      prepend Karafka::Pro::Routing::Features::ConsumerGroups::ParallelSegments::Group

      def name
        "test-group-parallel-1"
      end

      def to_h
        {}
      end
    end
  end

  describe "#parallel_segments" do
    context "when not previously configured" do
      it "initializes with default settings" do
        assert_equal 1, consumer_group.parallel_segments.count
        assert_same false, consumer_group.parallel_segments.active?
      end

      it "sets default merge_key" do
        assert_equal "-parallel-", consumer_group.parallel_segments.merge_key
      end

      it "sets default reducer" do
        assert_kind_of Proc, consumer_group.parallel_segments.reducer
      end

      it "sets default partitioner" do
        assert_nil consumer_group.parallel_segments.partitioner
      end
    end

    context "when configured with custom settings" do
      before do
        consumer_group.public_send(
          :parallel_segments=,
          count: 5,
          partitioner: ->(msg) { msg.key },
          reducer: ->(key) { key.hash % 5 },
          merge_key: "custom-key"
        )
      end

      it "uses provided count" do
        assert_equal 5, consumer_group.parallel_segments.count
      end

      it "marks as active when count > 1" do
        assert_same true, consumer_group.parallel_segments.active?
      end

      it "uses provided merge_key" do
        assert_equal "custom-key", consumer_group.parallel_segments.merge_key
      end

      it "uses provided partitioner" do
        assert_kind_of Proc, consumer_group.parallel_segments.partitioner
      end

      it "uses provided reducer" do
        assert_kind_of Proc, consumer_group.parallel_segments.reducer
      end
    end
  end

  describe "#parallel_segments?" do
    context "when segments count is 1" do
      before { consumer_group.public_send(:parallel_segments=, count: 1) }

      it { assert_same false, consumer_group.parallel_segments? }
    end

    context "when segments count is greater than 1" do
      before { consumer_group.public_send(:parallel_segments=, count: 2) }

      it { assert_same true, consumer_group.parallel_segments? }
    end
  end

  describe "#segment_id" do
    context "when a segment is not assigned" do
      it "returns -1 even when the name ends with the merge_key and a number" do
        assert_equal(-1, consumer_group.segment_id)
      end

      context "when parallel segments are not active" do
        before { consumer_group.public_send(:parallel_segments=, count: 1) }

        it "returns -1" do
          assert_equal(-1, consumer_group.segment_id)
        end
      end
    end

    context "when a segment is assigned" do
      before do
        consumer_group.stubs(:name).returns("app11")
        consumer_group.public_send(:parallel_segments=, count: 2, merge_key: "1")
        consumer_group.assign_segment("app", 1)
      end

      it "returns the assigned id" do
        assert_equal 1, consumer_group.segment_id
      end
    end

    context "when a segment with the default merge_key is assigned" do
      before do
        consumer_group.stubs(:name).returns("test-group-parallel-2")
        consumer_group.public_send(:parallel_segments=, count: 3)
        consumer_group.assign_segment("test-group", 2)
      end

      it "returns the assigned id" do
        assert_equal 2, consumer_group.segment_id
      end
    end
  end

  describe "#segment_origin" do
    context "when a segment is not assigned" do
      it "returns the group name" do
        assert_equal "test-group-parallel-1", consumer_group.segment_origin
      end

      context "when the name contains the merge_key" do
        before do
          consumer_group.stubs(:name).returns("original-parallel-group")
          consumer_group.public_send(:parallel_segments=, count: 3)
        end

        it "returns the full group name" do
          assert_equal "original-parallel-group", consumer_group.segment_origin
        end
      end
    end

    context "when a segment is assigned" do
      before do
        consumer_group.stubs(:name).returns("app11")
        consumer_group.public_send(:parallel_segments=, count: 2, merge_key: "1")
        consumer_group.assign_segment("app", 1)
      end

      it "returns the assigned origin" do
        assert_equal "app", consumer_group.segment_origin
      end
    end

    context "when a segment with the default merge_key is assigned" do
      before do
        consumer_group.stubs(:name).returns("orders-parallel-svc-parallel-2")
        consumer_group.public_send(:parallel_segments=, count: 3)
        consumer_group.assign_segment("orders-parallel-svc", 2)
      end

      it "returns the assigned origin" do
        assert_equal "orders-parallel-svc", consumer_group.segment_origin
      end
    end
  end

  describe "#to_h" do
    before do
      consumer_group.public_send(
        :parallel_segments=,
        count: 3,
        merge_key: "test-key"
      )
    end

    it "includes parallel segments configuration" do
      result = consumer_group.to_h
      assert_includes result, :parallel_segments
      assert_predicate result, :frozen?
    end

    it "serializes parallel segments config correctly" do
      parallel_segments_config = consumer_group.to_h[:parallel_segments]
      assert_equal 3, parallel_segments_config[:count]
      assert_equal "test-key", parallel_segments_config[:merge_key]
    end
  end

  describe "default reducer behavior" do
    let(:default_reducer) { consumer_group.parallel_segments.reducer }
    let(:count) { 5 }

    before { consumer_group.public_send(:parallel_segments=, count: count) }

    it "distributes keys across available segments" do
      results = (1..10).map { |i| default_reducer.call(i) }
      assert_operator results.uniq.size, :>, 1
      assert_same true, results.all? { |r| r < count }
    end
  end
end
