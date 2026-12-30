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
  let(:filter) do
    described_class.new(
      segment_id: segment_id,
      partitioner: partitioner,
      reducer: reducer
    )
  end

  let(:segment_id) { 1 }
  let(:partitioner) { ->(message) { message.key } }
  let(:reducer) { ->(parallel_key) { parallel_key.to_s.sum % 2 } }

  describe "#initialize" do
    it "sets the segment_id" do
      assert_equal segment_id, filter.instance_variable_get(:@segment_id)
    end

    it "sets the partitioner" do
      assert_equal partitioner, filter.instance_variable_get(:@partitioner)
    end

    it "sets the reducer" do
      assert_equal reducer, filter.instance_variable_get(:@reducer)
    end

    it "calls super" do
      # Base is initialized with default values
      assert_same false, filter.applied?
    end

    context "with different values" do
      let(:segment_id) { 5 }
      let(:partitioner) { ->(message) { message.headers["custom_key"] } }
      let(:reducer) { ->(parallel_key) { parallel_key.hash % 10 } }

      it "sets different segment_id correctly" do
        assert_equal 5, filter.instance_variable_get(:@segment_id)
      end

      it "sets different partitioner correctly" do
        assert_equal partitioner, filter.instance_variable_get(:@partitioner)
      end

      it "sets different reducer correctly" do
        assert_equal reducer, filter.instance_variable_get(:@reducer)
      end
    end
  end

  describe "inheritance hierarchy" do
    it "inherits from Processing::Filters::Base" do
      assert_equal Karafka::Pro::Processing::ConsumerGroups::Filters::Base, described_class.superclass
    end
  end

  describe "required methods" do
    it "does not implement apply! method" do
      assert_raises(NotImplementedError) { filter.apply!([]) }
    end

    it "inherits applied? method from parent" do
      assert_same false, filter.applied?
    end
  end

  describe "argument validation" do
    context "with missing required arguments" do
      it "raises an error when segment_id is missing" do
        assert_raises(ArgumentError) do
          described_class.new(
            partitioner: partitioner,
            reducer: reducer
          )
        end
      end

      it "raises an error when partitioner is missing" do
        assert_raises(ArgumentError) do
          described_class.new(
            segment_id: segment_id,
            reducer: reducer
          )
        end
      end

      it "raises an error when reducer is missing" do
        assert_raises(ArgumentError) do
          described_class.new(
            segment_id: segment_id,
            partitioner: partitioner
          )
        end
      end
    end

    context "with invalid argument types" do
      it "accepts any type for segment_id" do
        described_class.new(
          segment_id: "string_id",
          partitioner: partitioner,
          reducer: reducer
        )
      end

      it "raises no error when partitioner is not callable" do
        # In a real scenario this would fail later, but the constructor doesn't validate
        # callability
        described_class.new(
          segment_id: segment_id,
          partitioner: "not_callable",
          reducer: reducer
        )
      end

      it "raises no error when reducer is not callable" do
        # In a real scenario this would fail later, but the constructor doesn't validate
        # callability
        described_class.new(
          segment_id: segment_id,
          partitioner: partitioner,
          reducer: "not_callable"
        )
      end
    end
  end
end
