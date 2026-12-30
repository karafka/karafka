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
  let(:filter_calls) { [] }

  let(:consumer_group) { build(:routing_consumer_group) }

  let(:base_topic_class) do
    Class.new(build(:routing_topic).class) do
      attr_writer :manual_offset_management

      attr_reader :builder

      def manual_offset_management?
        @manual_offset_management
      end

      # Override filter to avoid double calls and track the builder
      alias_method :original_filter, :filter

      def filter(builder)
        @builder = builder
        original_filter(builder)
      end
    end
  end

  let(:topic_class) do
    Class.new(base_topic_class) do
      prepend Karafka::Pro::Routing::Features::ConsumerGroups::ParallelSegments::Topic
    end
  end

  let(:parallel_segments_enabled) { true }
  let(:parallel_segments_config) do
    Karafka::Pro::Routing::Features::ConsumerGroups::ParallelSegments::Config.new(
      active: true,
      count: 3,
      merge_key: "-parallel-",
      partitioner: -> { 1 },
      reducer: -> { 1 }
    )
  end

  let(:consumer_group_name) { "group-name-parallel-1" }
  let(:mom_enabled) { false }

  before do
    consumer_group.stubs(
      parallel_segments?: parallel_segments_enabled,
      parallel_segments: parallel_segments_config,
      name: consumer_group_name
    )
    consumer_group.assign_segment("group-name", 1)
  end

  context "when parallel segments are disabled" do
    let(:parallel_segments_enabled) { false }
    let(:mom_enabled) { false }

    it "does not add any filters" do
      # We use a spy for the topic so we can check if filter is called
      topic_spy = stub_everything.responds_like_instance_of(base_topic_class)
      topic_class.stubs(:new).returns(topic_spy)
      topic_spy.stubs(:filter).with { |*args| filter_calls << args }
      topic_spy.stubs(:manual_offset_management?).returns(mom_enabled)

      # Create new topic
      topic_class.new("test", consumer_group)

      # Verify filter wasn't called
      assert_equal [], filter_calls
    end
  end

  context "when parallel segments are enabled" do
    let(:parallel_segments_enabled) { true }

    context "when manual offset management is enabled" do
      let(:mom_enabled) { true }

      it "adds MoM filter" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify filter type
        assert_instance_of Karafka::Pro::Processing::ConsumerGroups::ParallelSegments::Filters::Mom, filter
      end

      it "configures filter with correct group_id" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify group_id
        assert_equal 1, filter.instance_variable_get(:@segment_id)
      end

      it "configures filter with partitioner from config" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify partitioner
        assert_equal parallel_segments_config.partitioner, filter.instance_variable_get(:@partitioner)
      end

      it "configures filter with reducer from config" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify reducer
        assert_equal parallel_segments_config.reducer, filter.instance_variable_get(:@reducer)
      end
    end

    context "when manual offset management is disabled" do
      let(:mom_enabled) { false }

      it "adds Default filter" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify filter type
        assert_instance_of Karafka::Pro::Processing::ConsumerGroups::ParallelSegments::Filters::Default, filter
      end

      it "configures filter with correct group_id" do
        # Create and configure the topic
        topic = topic_class.new("test", consumer_group)
        topic.manual_offset_management = mom_enabled

        # Get the builder and call it to create the filter
        builder = topic.builder
        filter = builder.call(topic, 0)

        # Verify group_id
        assert_equal 1, filter.instance_variable_get(:@segment_id)
      end
    end
  end
end
