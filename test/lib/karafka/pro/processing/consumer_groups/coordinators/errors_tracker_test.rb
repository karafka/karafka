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
  let(:tracker) { described_class.new(topic, 0) }

  let(:topic) { build(:routing_topic) }

  context "when there are no errors" do
    it { assert_equal [], tracker.to_a }
    it { assert_equal 0, tracker.size }
    it { assert_same true, tracker.empty? }
  end

  context "when we have 100 elements and want to push another" do
    before do
      100.times { |i| tracker << i }
      tracker << 101
    end

    it "expect to evict oldest element from tracker errors" do
      assert_equal 101, tracker.size
      refute_includes tracker, 0
      assert_includes tracker, 1
      assert_includes tracker, 101
    end

    it { assert_kind_of Array, tracker.all }

    it "expect to have the newest as last" do
      assert_equal 101, tracker.last
    end

    it "expect to be empty after clear" do
      tracker.clear
      assert_same true, tracker.empty?
    end
  end

  context "when using granular counts tracking" do
    let(:error_class_a) { Class.new(StandardError) }
    let(:error_class_b) { Class.new(StandardError) }

    before do
      3.times { tracker << error_class_a.new }
      2.times { tracker << error_class_b.new }
    end

    it "correctly counts occurrences of each error class" do
      assert_equal 3, tracker.counts[error_class_a]
      assert_equal 2, tracker.counts[error_class_b]
    end

    it "maintains counts after clearing errors" do
      tracker.clear
      assert_empty tracker.counts
      assert_same true, tracker.empty?
    end

    it "increments counts independently from errors storage limit" do
      200.times { tracker << error_class_a.new }
      assert_equal 203, tracker.counts[error_class_a]
      assert_equal 205, tracker.size
    end
  end

  describe "#trace_id" do
    it "generates a unique trace_id on initialization" do
      assert_kind_of String, tracker.trace_id
      assert_match(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/, tracker.trace_id)
    end

    it "generates different trace_ids for different tracker instances" do
      tracker1 = described_class.new(topic, 0)
      tracker2 = described_class.new(topic, 1)

      refute_equal tracker2.trace_id, tracker1.trace_id
    end

    it "updates trace_id when an error is added" do
      original_trace_id = tracker.trace_id

      tracker << StandardError.new("test error")

      refute_equal original_trace_id, tracker.trace_id
      assert_kind_of String, tracker.trace_id
    end

    it "generates a new trace_id for each error added" do
      tracker << StandardError.new("first error")
      first_trace_id = tracker.trace_id

      tracker << StandardError.new("second error")
      second_trace_id = tracker.trace_id

      refute_equal second_trace_id, first_trace_id
    end

    it "maintains trace_id when accessing other methods" do
      tracker << StandardError.new("test error")
      trace_id_before = tracker.trace_id

      # Access various methods that shouldn't change trace_id
      tracker.size
      tracker.empty?
      tracker.last
      tracker.all
      tracker.each { |_| }

      assert_equal trace_id_before, tracker.trace_id
    end

    it "does not change trace_id when clearing errors" do
      tracker << StandardError.new("test error")
      trace_id_before_clear = tracker.trace_id

      tracker.clear

      assert_equal trace_id_before_clear, tracker.trace_id
    end
  end
end
