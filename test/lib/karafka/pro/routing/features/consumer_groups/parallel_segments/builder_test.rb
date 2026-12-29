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
  let(:new_calls) { [] }
  let(:push_calls) { [] }
  let(:assign_segment_calls) { Hash.new { |calls, group| calls[group] = [] } }

  let(:builder) { builder_class.new }

  let(:builder_class) do
    Class.new(Karafka::Routing::Builder) do
      prepend Karafka::Pro::Routing::Features::ConsumerGroups::ParallelSegments::Builder
    end
  end

  let(:parallel_segments_config) do
    Karafka::Pro::Routing::Features::ConsumerGroups::ParallelSegments::Config.new(
      active: parallel_active,
      count: segments_count,
      merge_key: "-parallel-",
      partitioner: nil,
      reducer: ->(key) { key }
    )
  end

  let(:parallel_active) { false }
  let(:segments_count) { 1 }

  describe "#consumer_group" do
    context "when reopening an existing consumer group" do
      let(:consumer_group) { stub(name: "test-group").responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group) }
      let(:proxy) { stub(target: consumer_group).responds_like_instance_of(Karafka::Routing::Proxy) }

      before do
        builder.stubs(:consumer_groups).returns([consumer_group])
        Karafka::Routing::Proxy.stubs(:new).returns(proxy)
      end

      it "uses the existing consumer group" do
        # Built before the stub, as it uses the stubbed class
        consumer_group
        Karafka::Routing::ConsumerGroups::Group.stubs(:new).with { |*args| new_calls << args }
        builder.consumer_group("test-group") { nil }
        assert_equal [], new_calls
      end
    end

    context "when creating a new consumer group" do
      let(:proxy_block) { proc {} }

      before do
        builder.stubs(:consumer_groups).returns([])
        builder.stubs(:<<).with { |*args| push_calls << args }
      end

      context "with parallel segments disabled" do
        let(:parallel_active) { false }
        let(:temp_consumer_group) do
          stub(name: "test-group").responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
        end

        let(:temp_target) do
          stub(parallel_segments: parallel_segments_config).responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
        end

        let(:temp_proxy) do
          stub(target: temp_target).responds_like_instance_of(Karafka::Routing::Proxy)
        end

        before do
          Karafka::Routing::ConsumerGroups::Group.stubs(:new).returns(temp_consumer_group)
          Karafka::Routing::Proxy.stubs(:new).returns(temp_proxy)
        end

        it "creates a single consumer group" do
          builder.consumer_group("test-group", &proxy_block)
          assert_equal 1, push_calls.size
        end
      end

      context "with parallel segments enabled" do
        let(:parallel_active) { true }
        let(:segments_count) { 3 }

        let(:temp_consumer_group) do
          stub(name: "test-group").responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
        end

        let(:temp_target) do
          stub(parallel_segments: parallel_segments_config).responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
        end

        let(:temp_proxy) do
          stub(target: temp_target).responds_like_instance_of(Karafka::Routing::Proxy)
        end

        let(:segment_groups) do
          (0...segments_count).map do |i|
            stub(name: "test-group-parallel-#{i}").responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
          end
        end

        before do
          Karafka::Routing::ConsumerGroups::Group.stubs(:new).returns(temp_consumer_group)

          Karafka::Routing::Proxy.stubs(:new).with(temp_consumer_group).returns(temp_proxy)

          segment_groups.each_with_index do |segment_group, i|
            segment_proxy = stub(target: segment_group).responds_like_instance_of(Karafka::Routing::Proxy)

            Karafka::Routing::ConsumerGroups::Group.stubs(:new).with("test-group-parallel-#{i}").returns(segment_group)

            Karafka::Routing::Proxy.stubs(:new).with(segment_group).returns(segment_proxy)

            segment_group.stubs(:assign_segment).with { |*args| assign_segment_calls[i] << args }
          end
        end

        it "creates multiple consumer groups based on the count" do
          builder.consumer_group("test-group", &proxy_block)
          assert_equal segments_count, push_calls.size
        end

        it "assigns the origin and the id to each of the segment groups" do
          builder.consumer_group("test-group", &proxy_block)

          segments_count.times do |i|
            assert_equal [["test-group", i]], assign_segment_calls[i]
          end
        end

        it "uses the merge key in the group names" do
          created = [temp_consumer_group, *segment_groups]

          Karafka::Routing::ConsumerGroups::Group
            .stubs(:new)
            .with { |*args| new_calls << args }
            .returns(*created)

          builder.consumer_group("test-group", &proxy_block)

          assert_equal(
            %w[test-group test-group-parallel-0 test-group-parallel-1 test-group-parallel-2],
            new_calls.map(&:first)
          )
        end
      end
    end

    context "with a real builder and real groups" do
      let(:builder) { Karafka::App.config.internal.routing.builder.class.new }

      after { builder.clear }

      %w[-parallel- -seg- 0 1 11].each do |key|
        context "when the merge_key is #{key.inspect}" do
          let(:origin) { (key == "-seg-") ? "orders-seg-svc" : "orders" }

          before do
            group_name = origin
            merge_key = key

            builder.draw do
              consumer_group group_name do
                parallel_segments(
                  count: 3,
                  merge_key: merge_key,
                  partitioner: ->(message) { message.key }
                )

                topic "test" do
                  consumer Class.new(Karafka::BaseConsumer)
                end
              end
            end
          end

          it "builds the segment names out of the origin, the merge_key and the index" do
            assert_equal((0..2).map { |i| "#{origin}#{key}#{i}" }, builder.map(&:name))
          end

          it "assigns each segment its id" do
            assert_equal [0, 1, 2], builder.map(&:segment_id)
          end

          it "assigns each segment the origin consumer group name" do
            assert_equal [origin], builder.map(&:segment_origin).uniq
          end
        end
      end

      context "when the consumer group id is a symbol" do
        before do
          builder.draw do
            consumer_group :orders do
              parallel_segments(
                count: 2,
                merge_key: "1",
                partitioner: ->(message) { message.key }
              )

              topic "test" do
                consumer Class.new(Karafka::BaseConsumer)
              end
            end
          end
        end

        it "assigns each segment the origin consumer group name as a string" do
          assert_equal %w[orders orders], builder.map(&:segment_origin)
        end
      end
    end
  end
end
