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
  let(:topic) { build(:routing_topic) }

  describe "#pause" do
    context "when pause has not been called" do
      it "returns a Config object with default values" do
        assert_kind_of Karafka::Pro::Routing::Features::ConsumerGroups::Pausing::Config, topic.pause
        assert_same false, topic.pause.active?
        assert_equal 1, topic.pause.timeout
        assert_equal 1, topic.pause.max_timeout
        assert_same false, topic.pause.with_exponential_backoff
        assert_same false, topic.pause.with_exponential_backoff?
      end
    end

    context "when called without arguments repeatedly" do
      it "returns the same memoized config" do
        assert_same topic.pause, topic.pause
      end
    end

    context "when setting only timeout with rest of defaults" do
      before { topic.pause(timeout: 100) }

      it "expect to change only timeout in config" do
        assert_equal 100, topic.pause.timeout
        assert_equal 1, topic.pause.max_timeout
        assert_same false, topic.pause.with_exponential_backoff
        assert_same true, topic.pause.active?
      end
    end

    context "when setting only max_timeout with rest of defaults" do
      before { topic.pause(max_timeout: 100) }

      it "expect to change only max_timeout in config" do
        assert_equal 1, topic.pause.timeout
        assert_equal 100, topic.pause.max_timeout
        assert_same false, topic.pause.with_exponential_backoff
        assert_same true, topic.pause.active?
      end
    end

    context "when setting only with_exponential_backoff with rest of defaults" do
      before { topic.pause(with_exponential_backoff: true) }

      it "expect to change only with_exponential_backoff in config" do
        assert_equal 1, topic.pause.timeout
        assert_equal 1, topic.pause.max_timeout
        assert_same true, topic.pause.with_exponential_backoff
        assert_same true, topic.pause.with_exponential_backoff?
        assert_same true, topic.pause.active?
      end
    end

    context "when we change all" do
      before do
        topic.pause(
          timeout: 100,
          max_timeout: 150,
          with_exponential_backoff: true
        )
      end

      it "expect to change all in config" do
        assert_equal 100, topic.pause.timeout
        assert_equal 150, topic.pause.max_timeout
        assert_same true, topic.pause.with_exponential_backoff
        assert_same true, topic.pause.active?
      end
    end

    context "when routing defaults set a pause" do
      let(:builder) { Karafka::App.routes }
      let(:consumer_class) { Class.new(Karafka::BaseConsumer) }
      let(:drawn_topic) { builder.first.topics.first }

      before do
        consumer = consumer_class

        builder.draw do
          defaults do
            pause(timeout: 1_000, max_timeout: 10_000)
            pause(with_exponential_backoff: true)
          end

          topic(:a) do
            consumer consumer
            pause(timeout: 5_000)
            pause(max_timeout: 50_000)
          end

          topic(:b) do
            consumer consumer
          end
        end
      end

      it "expect the topic own pause to win over the defaults one" do
        assert_equal(
          {
            active: true,
            timeout: 5_000,
            max_timeout: 50_000,
            with_exponential_backoff: false
          },
          drawn_topic.pause.to_h
        )
      end

      it "expect the defaults pause to apply to a topic without its own pause" do
        assert_equal(
          {
            active: true,
            timeout: 1_000,
            max_timeout: 10_000,
            with_exponential_backoff: true
          },
          builder.first.topics.last.pause.to_h
        )
      end
    end
  end

  describe "#pause?" do
    context "when pause has not been called" do
      it { assert_same false, topic.pause? }
    end

    context "when pause has been called" do
      before { topic.pause(timeout: 100) }

      it { assert_same true, topic.pause? }
    end
  end

  describe "#to_h" do
    it { assert_same true, topic.to_h.key?(:pause) }

    context "when pause is configured" do
      before { topic.pause(timeout: 100, max_timeout: 200, with_exponential_backoff: true) }

      it "includes pause config hash" do
        pause_hash = topic.to_h[:pause]
        assert_same true, pause_hash[:active]
        assert_equal 100, pause_hash[:timeout]
        assert_equal 200, pause_hash[:max_timeout]
        assert_same true, pause_hash[:with_exponential_backoff]
      end
    end
  end
end
