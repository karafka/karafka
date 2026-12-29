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
  let(:config) { described_class.new(factories: factories) }

  describe "#active?" do
    context "when there are factories" do
      let(:factories) { [1] }

      it { assert_same true, config.active? }
    end

    context "when there are no factories" do
      let(:factories) { [] }

      it { assert_same false, config.active? }
    end
  end

  describe "#filters" do
    context "when no factories are registered" do
      let(:factories) { [] }

      it { assert_equal [], config.filters }
    end

    context "when factories are registered" do
      let(:factories) do
        [
          -> { 1 },
          -> { 2 }
        ]
      end

      it "expect to use them to build" do
        assert_equal [1, 2], config.filters
      end
    end

    context "when factories require the topic and partition" do
      let(:config) { topic.filtering }

      let(:builder) { Karafka::App.config.internal.routing.builder.class.new }
      let(:topic) { builder.first.topics.first }
      let(:filters_scope) { Karafka::Pro::Processing::ConsumerGroups::Filters }
      let(:segments_scope) { Karafka::Pro::Processing::ConsumerGroups::ParallelSegments::Filters }

      before do
        builder.draw do
          consumer_group :test do
            parallel_segments(count: 2, partitioner: ->(message) { message.key })

            topic :test do
              consumer Class.new(Karafka::BaseConsumer)
              inline_insights(required: true)
              expire_in(1_000)
              delay_by(1_000)
              filter(->(topic, partition) { [topic.name, partition] })
            end
          end
        end
      end

      after { builder.clear }

      it "expect to build each filter for the given topic partition" do
        filters = config.filters(topic, 2)

        assert_equal [
          segments_scope::Default,
          filters_scope::InlineInsightsDelayer,
          filters_scope::Expirer,
          filters_scope::Delayer,
          Array
        ], filters.map(&:class)
        assert_equal [topic.name, 2], filters.last
      end
    end
  end

  describe "#to_h" do
    let(:factories) { [1] }

    it { assert_equal factories, config.to_h[:factories] }
    it { assert_same true, config.to_h[:active] }
  end
end
