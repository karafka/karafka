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

  describe "#patterns" do
    context "when we use patterns without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.patterns.active?
      end
    end

    context "when we use patterns with a active and a type" do
      it "expect to use proper active status" do
        topic.patterns(active: true, type: 1)
        assert_same true, topic.patterns.active?
      end
    end

    context "when we use patterns multiple times with different values" do
      before do
        topic.patterns(active: true)
        topic.expire_in(false)
      end

      it "expect to use proper active status" do
        assert_same true, topic.patterns.active?
      end
    end
  end

  describe "#patterns?" do
    context "when active" do
      before { topic.patterns(active: true) }

      it { assert_same true, topic.patterns? }
    end

    context "when not active" do
      before { topic.patterns }

      it { assert_same false, topic.patterns? }
    end
  end

  describe "#active?" do
    context "when there are no topics in the topics" do
      it { assert_same true, topic.active? }
    end

    context "when our topic name is in server topics" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, topic.name)
      end

      it { assert_same true, topic.active? }
    end

    context "when there is only a pattern matcher active topic and not in included" do
      before do
        topic.patterns.type = :matcher
        topic.patterns.active = true

        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, "z")
      end

      it "expect not to be active because there is an explicit include request" do
        assert_same false, topic.active?
      end
    end

    context "when there is only a pattern matcher inactive topic and not in included" do
      before do
        topic.patterns.type = :matcher
        topic.patterns.active = true
        topic.active(false)

        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, "z")
      end

      it "expect to always be active despite not being included" do
        assert_same false, topic.active?
      end
    end

    context "when there is only a pattern matcher active topic and not in excluded" do
      before do
        topic.patterns.type = :matcher
        topic.patterns.active = true

        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .exclude(:topics, "z")
      end

      it "expect to always be active" do
        assert_same true, topic.active?
      end
    end

    context "when there is only a pattern matcher active topic and being in excluded" do
      before do
        topic.patterns.type = :matcher
        topic.patterns.active = true

        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .exclude(:topics, topic.name)
      end

      it "expect to not be active because it was explicitely excluded" do
        assert_same false, topic.active?
      end
    end

    context "when there is only a pattern matcher inactive topic and being in excluded" do
      before do
        topic.patterns.type = :matcher
        topic.patterns.active = false

        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .exclude(:topics, topic.name)
      end

      it "expect not to be active as it was switched to inactive" do
        assert_same false, topic.active?
      end
    end

    context "when our topic name is not in server topics" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, "na")
      end

      it { assert_same false, topic.active? }
    end

    context "when we set the topic to active via #active" do
      before { topic.active(true) }

      it { assert_same true, topic.active? }
    end

    context "when we set the topic to inactive via #active" do
      before { topic.active(false) }

      it { assert_same false, topic.active? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.patterns.to_h, topic.to_h[:patterns] }
  end

  describe "#subscription_name" do
    context "when this is a regular topic" do
      it { assert_equal topic.name, topic.subscription_name }
    end

    context "when it is an active pattern matching topic" do
      before do
        topic.patterns(
          active: true,
          type: :matcher,
          pattern: Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern.new(nil, /xda/, -> {})
        )
      end

      it { assert_equal topic.patterns.pattern.regexp_string, topic.subscription_name }
    end
  end
end
