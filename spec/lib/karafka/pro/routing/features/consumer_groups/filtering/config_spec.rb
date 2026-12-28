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
  subject(:config) { described_class.new(factories: factories) }

  describe "#active?" do
    context "when there are factories" do
      let(:factories) { [1] }

      it { expect(config.active?).to be(true) }
    end

    context "when there are no factories" do
      let(:factories) { [] }

      it { expect(config.active?).to be(false) }
    end
  end

  describe "#filters" do
    context "when no factories are registered" do
      let(:factories) { [] }

      it { expect(config.filters).to eq([]) }
    end

    context "when factories are registered" do
      let(:factories) do
        [
          -> { 1 },
          -> { 2 }
        ]
      end

      it "expect to use them to build" do
        expect(config.filters).to eq([1, 2])
      end
    end

    context "when factories require the topic and partition" do
      subject(:config) { topic.filtering }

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

        expect(filters.map(&:class)).to eq(
          [
            segments_scope::Default,
            filters_scope::InlineInsightsDelayer,
            filters_scope::Expirer,
            filters_scope::Delayer,
            Array
          ]
        )
        expect(filters.last).to eq([topic.name, 2])
      end
    end

    context "when the built-in filters are declared in different routing orders" do
      let(:builder) { Karafka::App.config.internal.routing.builder.class.new }
      let(:topic) { builder.first.topics.first }
      let(:filters_scope) { Karafka::Pro::Processing::ConsumerGroups::Filters }

      # Topic-level DSL calls in declaration order => filter classes Karafka must run, in order.
      # The built-in Throttler always runs after the built-in filters that drop or hold messages.
      cases = {
        "throttle is declared alone" => [
          -> { throttle(limit: 5, interval: 1_000) },
          %i[throttler]
        ],
        "expire_in is declared before throttle" => [
          lambda do
            expire_in(1_000)
            throttle(limit: 5, interval: 1_000)
          end,
          %i[expirer throttler]
        ],
        "throttle is declared before a custom filter" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            filter(->(topic, partition) { [topic.name, partition] })
          end,
          %i[throttler user1]
        ],
        "throttle is declared before expire_in" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            expire_in(1_000)
          end,
          %i[expirer throttler]
        ],
        "throttle is declared before delay_by" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            delay_by(1_000)
          end,
          %i[delayer throttler]
        ],
        "throttle is declared before required inline insights" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            inline_insights(required: true)
          end,
          %i[insights throttler]
        ],
        "throttle is declared before expire_in and delay_by" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            expire_in(1_000)
            delay_by(1_000)
          end,
          %i[expirer delayer throttler]
        ],
        "throttle is declared before a custom filter and expire_in" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            filter(->(topic, partition) { [topic.name, partition] })
            expire_in(1_000)
          end,
          %i[expirer throttler user1]
        ],
        "custom filters are declared around throttle and expire_in" => [
          lambda do
            filter(->(topic, partition) { [topic.name, partition] })
            throttle(limit: 5, interval: 1_000)
            expire_in(1_000)
            filter(->(topic, partition) { { partition: partition } })
          end,
          %i[user1 expirer throttler user2]
        ],
        "throttle is declared before expire_in, a custom filter and delay_by" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            expire_in(1_000)
            filter(->(topic, partition) { [topic.name, partition] })
            delay_by(1_000)
          end,
          %i[expirer delayer throttler user1]
        ],
        "a user-built Throttler is declared before expire_in" => [
          lambda do
            filter(->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(5, 1_000) })
            expire_in(1_000)
          end,
          %i[throttler expirer]
        ],
        "throttle without a limit is declared before expire_in" => [
          lambda do
            throttle
            expire_in(1_000)
          end,
          %i[expirer]
        ],
        "throttle is declared before a custom filter and not-required inline insights" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            filter(->(topic, partition) { [topic.name, partition] })
            inline_insights(true)
          end,
          %i[throttler user1]
        ],
        "expire_in is declared a second time after throttle" => [
          lambda do
            throttle(limit: 5, interval: 1_000)
            expire_in(1_000)
            filter(->(topic, partition) { [topic.name, partition] })
            expire_in(2_000)
          end,
          %i[expirer throttler user1]
        ]
      }

      cases.each do |description, (dsl, expected_names)|
        context "when #{description}" do
          subject(:config) { topic.filtering }

          before do
            builder.draw do
              consumer_group :test do
                topic :test do
                  consumer Class.new(Karafka::BaseConsumer)
                  instance_exec(&dsl)
                end
              end
            end
          end

          after { builder.clear }

          it "expect the filters to be built in the expected order" do
            classes = {
              throttler: filters_scope::Throttler,
              expirer: filters_scope::Expirer,
              delayer: filters_scope::Delayer,
              insights: filters_scope::InlineInsightsDelayer,
              user1: Array,
              user2: Hash
            }

            expect(config.filters(topic, 2).map(&:class)).to eq(classes.values_at(*expected_names))
          end
        end
      end
    end

    context "when parallel segments are used and throttle is declared before expire_in" do
      subject(:config) { topic.filtering }

      let(:builder) { Karafka::App.config.internal.routing.builder.class.new }
      let(:topic) { builder.first.topics.first }

      before do
        builder.draw do
          consumer_group :test do
            parallel_segments(count: 2, partitioner: ->(message) { message.key })

            topic :test do
              consumer Class.new(Karafka::BaseConsumer)
              throttle(limit: 5, interval: 1_000)
              expire_in(1_000)
            end
          end
        end
      end

      after { builder.clear }

      it "expect the throttler to run after the segments filter and the expirer" do
        expect(config.filters(topic, 2).map(&:class)).to eq(
          [
            Karafka::Pro::Processing::ConsumerGroups::ParallelSegments::Filters::Default,
            Karafka::Pro::Processing::ConsumerGroups::Filters::Expirer,
            Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler
          ]
        )
      end
    end

    context "when expire_in comes from routing defaults and throttle from the topic block" do
      subject(:config) { topic.filtering }

      let(:topic) { Karafka::App.routes.first.topics.first }

      before do
        Karafka::App.routes.draw do
          defaults do
            expire_in(1_000)
          end

          consumer_group :test do
            topic :test do
              consumer Class.new(Karafka::BaseConsumer)
              throttle(limit: 5, interval: 1_000)
            end
          end
        end
      end

      after { Karafka::App.routes.clear }

      it "expect the expirer to run before the throttler" do
        expect(config.filters(topic, 2).map(&:class)).to eq(
          [
            Karafka::Pro::Processing::ConsumerGroups::Filters::Expirer,
            Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler
          ]
        )
      end
    end
  end

  describe "#register" do
    let(:factories) { [] }

    context "when factories are registered from the last stage to the first" do
      before do
        config.register(:throttler, :limit)
        config.register(:expirer, :eligibility)
        config.register(:segments, :segment)
      end

      it { expect(config.factories).to eq(%i[segments expirer throttler]) }
    end

    context "when factories are registered from the first stage to the last" do
      before do
        config.register(:segments, :segment)
        config.register(:expirer, :eligibility)
        config.register(:throttler, :limit)
      end

      it { expect(config.factories).to eq(%i[segments expirer throttler]) }
    end

    context "when many factories are registered in the same stages" do
      before do
        config.register(:throttler1, :limit)
        config.register(:expirer, :eligibility)
        config.register(:throttler2, :limit)
        config.register(:delayer, :eligibility)
        config.register(:insights, :eligibility)
      end

      it "expect to keep the declaration order within each stage" do
        expect(config.factories).to eq(%i[expirer delayer insights throttler1 throttler2])
      end
    end

    context "when there are custom factories without a stage" do
      before do
        config.factories << :custom1
        config.register(:expirer, :eligibility)
        config.factories << :custom2
        config.register(:throttler, :limit)
        config.factories << :custom3
        config.register(:delayer, :eligibility)
      end

      it "expect not to move them and to insert right before the later stage" do
        expect(config.factories).to eq(
          %i[custom1 expirer custom2 delayer throttler custom3]
        )
      end
    end

    context "when there is no factory from a later stage" do
      before do
        config.factories << :custom
        config.register(:expirer, :eligibility)
      end

      it { expect(config.factories).to eq(%i[custom expirer]) }
    end

    context "when a custom factory is equal to a registered one" do
      let(:registered) { +"factory" }
      let(:custom) { +"factory" }

      before do
        config.factories << custom
        config.register(registered, :limit)
        config.register(:expirer, :eligibility)
      end

      it "expect not to treat the custom one as staged" do
        expect(config.factories).to eq([custom, :expirer, registered])
      end
    end

    context "when the stage is unknown" do
      it "expect to raise and not to add the factory" do
        expect { config.register(:expirer, :unknown) }
          .to raise_error(Karafka::Errors::UnsupportedCaseError, "unknown")

        expect(config.factories).to be_empty
      end
    end
  end

  describe "#to_h" do
    let(:factories) { [1] }

    it { expect(config.to_h.keys).to eq(%i[factories active]) }

    it { expect(config.to_h[:factories]).to eq(factories) }
    it { expect(config.to_h[:active]).to be(true) }
  end
end
