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

require "karafka/instrumentation/vendors/kubernetes/readiness_listener"

describe Karafka::Instrumentation::Vendors::Kubernetes::ReadinessListener do
  let(:listener) { described_class.new }

  # The full suite runs in random order and a prior test can leave `Karafka::App` in a `done?`
  # state; without pinning it here, that leaked state short-circuits `#evaluate_healthy` to
  # not-ready.
  before { Karafka::App.stubs(:done?).returns(false) }

  # Builds a family of `size` subscription groups sharing one consumer group and name, as Pro
  # multiplexing builds them, and configures the multiplexing of every group in the family.
  # @param size [Integer] how many subscription groups the family has (its multiplexing max)
  # @param name [String] subscription group name shared by the whole family
  # @param group [Karafka::Routing::ConsumerGroup] consumer group owning the family
  # @param boot [Integer] how many groups of the family start at boot
  # @param dynamic [Boolean] is the multiplexing dynamic (allowed to scale up and down)
  # @return [Array<Karafka::Routing::SubscriptionGroup>] the family subscription groups
  def build_family(size, name:, group:, boot:, dynamic: true)
    family = Array.new(size) do
      topics = Karafka::Routing::Topics.new([build(:routing_topic, group: group)])
      build(:routing_subscription_group, name: name, topics: topics)
    end

    family.each do |subscription_group|
      subscription_group.multiplexing.active = true
      subscription_group.multiplexing.min = dynamic ? 1 : size
      subscription_group.multiplexing.max = size
      subscription_group.multiplexing.boot = boot
    end

    family
  end

  # @param subscription_group [Karafka::Routing::SubscriptionGroup]
  # @return [Karafka::Core::Monitoring::Event] a `connection.listener.fetch_loop` event for
  #   this subscription group
  def fetch_loop_event(subscription_group)
    Karafka::Core::Monitoring::Event.new(
      "connection.listener.fetch_loop",
      { subscription_group: subscription_group }
    )
  end

  describe "#healthy? with multiplexed subscription-group families" do
    let(:group) { build(:routing_consumer_group, name: "group-mx") }

    context "when a dynamic family boots fewer groups than it has" do
      let(:family) { build_family(4, name: "mx", group: group, boot: 2) }

      before { Karafka::App.stubs(:subscription_groups).returns({ group => family }) }

      it "is not ready while only one booted group has polled" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        assert_same false, listener.healthy?
      end

      it "is ready once the booted groups polled, without waiting for the upscale-only ones" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[1]))
        assert_same true, listener.healthy?
      end
    end

    context "when a dynamic family boots all of its groups" do
      let(:family) { build_family(3, name: "mx", group: group, boot: 3) }

      before { Karafka::App.stubs(:subscription_groups).returns({ group => family }) }

      it "is not ready until every group has polled" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[1]))
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[2]))
        assert_same true, listener.healthy?
      end
    end

    context "when a static (non-dynamic) multiplexed family is present" do
      let(:family) { build_family(3, name: "mx", group: group, boot: 1, dynamic: false) }

      before { Karafka::App.stubs(:subscription_groups).returns({ group => family }) }

      it "expects every group, because static multiplexing starts them all" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[1]))
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[2]))
        assert_same true, listener.healthy?
      end
    end

    context "when a dynamic family runs next to a normal subscription group" do
      let(:family) { build_family(4, name: "mx", group: group, boot: 2) }
      let(:normal_group) { build(:routing_consumer_group, name: "group-normal") }
      let(:normal) do
        topics = Karafka::Routing::Topics.new([build(:routing_topic, group: normal_group)])
        build(:routing_subscription_group, name: "normal", topics: topics)
      end

      before do
        Karafka::App
          .stubs(:subscription_groups)
          .returns({ group => family, normal_group => [normal] })
      end

      it "waits for the booted groups and the normal group" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[1]))
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event(normal))
        assert_same true, listener.healthy?
      end
    end

    context "when a dynamic family and a normal group share one consumer group" do
      let(:family) { build_family(4, name: "mx", group: group, boot: 2) }
      let(:normal) do
        topics = Karafka::Routing::Topics.new([build(:routing_topic, group: group)])
        build(:routing_subscription_group, name: "normal", topics: topics)
      end

      before { Karafka::App.stubs(:subscription_groups).returns({ group => family + [normal] }) }

      it "waits for the normal group and not only for the booted ones" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[0]))
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family[1]))
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event(normal))
        assert_same true, listener.healthy?
      end
    end

    context "when two consumer groups have a same-named dynamic family" do
      let(:group_a) { build(:routing_consumer_group, name: "group-a") }
      let(:group_b) { build(:routing_consumer_group, name: "group-b") }
      let(:family_a) { build_family(2, name: "mx", group: group_a, boot: 1) }
      let(:family_b) { build_family(2, name: "mx", group: group_b, boot: 1) }

      before do
        Karafka::App
          .stubs(:subscription_groups)
          .returns({ group_a => family_a, group_b => family_b })
      end

      # The Pro manager groups listeners by name only, so this family spans both consumer
      # groups and starts only its first boot group - all in the first consumer group. The
      # second group's groups never start, so the probe must not wait for them.
      it "expects the boot set of the name-keyed family, not each group's boot set" do
        listener.on_connection_listener_fetch_loop(fetch_loop_event(family_a[0]))
        assert_same true, listener.healthy?
      end
    end
  end
end
