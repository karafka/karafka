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

RSpec.describe_current do
  subject(:builder) { builder_class.new }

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
      let(:consumer_group) { instance_double(Karafka::Routing::ConsumerGroups::Group, name: "test-group") }
      let(:proxy) { instance_double(Karafka::Routing::Proxy, target: consumer_group) }
      let(:consumer_group_class_spy) { class_spy(Karafka::Routing::ConsumerGroups::Group) }

      before do
        allow(builder).to receive(:consumer_groups).and_return([consumer_group])
        allow(Karafka::Routing::Proxy).to receive(:new).and_return(proxy)
      end

      it "uses the existing consumer group" do
        stub_const("Karafka::Routing::ConsumerGroups::Group", consumer_group_class_spy)
        builder.consumer_group("test-group") { nil }
        expect(consumer_group_class_spy).not_to have_received(:new)
      end
    end

    context "when creating a new consumer group" do
      let(:proxy_block) { proc {} }

      before do
        allow(builder).to receive(:consumer_groups).and_return([])
        allow(builder).to receive(:<<)
      end

      context "with parallel segments disabled" do
        let(:parallel_active) { false }
        let(:temp_consumer_group) do
          instance_double(Karafka::Routing::ConsumerGroups::Group, name: "test-group")
        end

        let(:temp_target) do
          instance_double(
            Karafka::Routing::ConsumerGroups::Group,
            parallel_segments: parallel_segments_config
          )
        end

        let(:temp_proxy) do
          instance_double(Karafka::Routing::Proxy, target: temp_target)
        end

        before do
          allow(Karafka::Routing::ConsumerGroups::Group).to receive(:new).and_return(temp_consumer_group)
          allow(Karafka::Routing::Proxy).to receive(:new).and_return(temp_proxy)
        end

        it "creates a single consumer group" do
          allow(builder).to receive(:<<)
          builder.consumer_group("test-group", &proxy_block)
          expect(builder).to have_received(:<<).once
        end
      end

      context "with parallel segments enabled" do
        let(:parallel_active) { true }
        let(:segments_count) { 3 }

        let(:temp_consumer_group) do
          instance_double(Karafka::Routing::ConsumerGroups::Group, name: "test-group")
        end

        let(:temp_target) do
          instance_double(
            Karafka::Routing::ConsumerGroups::Group,
            parallel_segments: parallel_segments_config
          )
        end

        let(:temp_proxy) do
          instance_double(Karafka::Routing::Proxy, target: temp_target)
        end

        let(:segment_groups) do
          (0...segments_count).map do |i|
            instance_double(
              Karafka::Routing::ConsumerGroups::Group,
              name: "test-group-parallel-#{i}"
            )
          end
        end

        before do
          allow(Karafka::Routing::ConsumerGroups::Group)
            .to receive(:new)
            .and_return(temp_consumer_group)

          allow(Karafka::Routing::Proxy)
            .to receive(:new)
            .with(temp_consumer_group, &proxy_block)
            .and_return(temp_proxy)

          segment_groups.each_with_index do |segment_group, i|
            segment_proxy = instance_double(Karafka::Routing::Proxy, target: segment_group)

            allow(Karafka::Routing::ConsumerGroups::Group)
              .to receive(:new)
              .with("test-group-parallel-#{i}")
              .and_return(segment_group)

            allow(Karafka::Routing::Proxy)
              .to receive(:new)
              .with(segment_group, &proxy_block)
              .and_return(segment_proxy)

            allow(segment_group).to receive(:assign_segment)
          end
        end

        it "creates multiple consumer groups based on the count" do
          allow(builder).to receive(:<<)
          builder.consumer_group("test-group", &proxy_block)
          expect(builder).to have_received(:<<).exactly(segments_count).times
        end

        it "assigns the origin and the id to each of the segment groups" do
          allow(builder).to receive(:<<)
          builder.consumer_group("test-group", &proxy_block)

          segment_groups.each_with_index do |segment_group, i|
            expect(segment_group).to have_received(:assign_segment).with("test-group", i)
          end
        end

        it "uses the merge key in the group names" do
          consumer_group_class_spy = class_spy(Karafka::Routing::ConsumerGroups::Group)
          stub_const("Karafka::Routing::ConsumerGroups::Group", consumer_group_class_spy)

          # Create the necessary doubles for the test
          temp_consumer_group = instance_double(
            Karafka::Routing::ConsumerGroups::Group,
            name: "test-group"
          )
          temp_target = instance_double(
            Karafka::Routing::ConsumerGroups::Group,
            parallel_segments: parallel_segments_config
          )
          temp_proxy = instance_double(Karafka::Routing::Proxy, target: temp_target)

          # Set up the initial stub for creating the temp group
          allow(consumer_group_class_spy).to receive(:new).and_return(temp_consumer_group)

          # Set up the proxy stub
          allow(Karafka::Routing::Proxy).to receive(:new)
            .with(temp_consumer_group, &proxy_block)
            .and_return(temp_proxy)

          # Set up stubs for the parallel segment groups
          segments_count.times do |i|
            group_name = "test-group-parallel-#{i}"
            segment_group = instance_double(Karafka::Routing::ConsumerGroups::Group, name: group_name)
            segment_proxy = instance_double(Karafka::Routing::Proxy, target: segment_group)

            allow(consumer_group_class_spy)
              .to receive(:new)
              .with(group_name)
              .and_return(segment_group)

            allow(Karafka::Routing::Proxy)
              .to receive(:new)
              .with(segment_group, &proxy_block)
              .and_return(segment_proxy)

            allow(segment_group).to receive(:assign_segment)
          end

          # Execute the action
          builder.consumer_group("test-group", &proxy_block)

          # Verify expectations
          expect(consumer_group_class_spy).to have_received(:new).with("test-group-parallel-0")
          expect(consumer_group_class_spy).to have_received(:new).with("test-group-parallel-1")
          expect(consumer_group_class_spy).to have_received(:new).with("test-group-parallel-2")
        end
      end
    end

    context "with a real builder and real groups" do
      subject(:builder) { Karafka::App.config.internal.routing.builder.class.new }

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
            expect(builder.map(&:name)).to eq((0..2).map { |i| "#{origin}#{key}#{i}" })
          end

          it "assigns each segment its id" do
            expect(builder.map(&:segment_id)).to eq([0, 1, 2])
          end

          it "assigns each segment the origin consumer group name" do
            expect(builder.map(&:segment_origin).uniq).to eq([origin])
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
          expect(builder.map(&:segment_origin)).to eq(%w[orders orders])
        end
      end
    end
  end
end
