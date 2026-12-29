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
  it { assert_operator described_class, :<, Karafka::Routing::Features::Base }

  describe "#post_setup" do
    let(:boot_listener_start_calls) { [] }
    let(:scaled_listener_start_calls) { [] }

    let(:consumer_group) { build(:routing_consumer_group) }
    let(:subscription_group) { build(:routing_subscription_group) }

    before do
      subscription_group.topics.first.subscription_group_details.merge!(
        multiplexing_max: 2,
        multiplexing_min: 1
      )
      Karafka::App.stubs(:subscription_groups).returns(consumer_group => [subscription_group])
    end

    after { Karafka.monitor.notifications_bus.clear }

    # @return [Array] multiplexing listeners subscribed to the statistics event
    def subscribed_listeners
      listeners = Karafka.monitor.listeners["statistics.emitted"]
      return [] unless listeners

      listeners.select do |listener|
        listener.is_a?(Karafka::Pro::Connection::ConsumerGroups::Multiplexing::Listener)
      end
    end

    context "when a second setup runs before the app is running" do
      before do
        described_class.post_setup(Karafka::App.config)
        described_class.post_setup(Karafka::App.config)
        Karafka.monitor.instrument("app.running")
      end

      # The second setup adds a second app.running handler, so app.running subscribes a second
      # listener. Both listeners only call Manager#notice, which merges the same statistics to
      # the same state, so the duplication has no observable effect and is left as is.
      it "expect to subscribe one multiplexing listener per setup" do
        assert_equal 2, subscribed_listeners.size
      end
    end

    context "when a second setup runs after the app is running" do
      before do
        described_class.post_setup(Karafka::App.config)
        Karafka.monitor.instrument("app.running")
        described_class.post_setup(Karafka::App.config)
      end

      # The second setup only adds another app.running handler. The event already passed, so
      # nothing is subscribed for this run. Only a later app.running would subscribe one
      # listener per handler.
      it "expect no extra listener until the next app running, then one per handler" do
        assert_equal 1, subscribed_listeners.size

        Karafka.monitor.instrument("app.running")

        assert_equal 3, subscribed_listeners.size
      end
    end

    context "when two listeners notice the same statistics" do
      let(:manager) { Karafka::Pro::Connection::ConsumerGroups::Manager.new }

      let(:statistics) { JSON.parse(fixture_file("statistics.json")) }
      let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
      let(:routing_topic1) { build(:routing_topic) }
      let(:routing_topic2) { build(:routing_topic) }
      let(:second_consumer_group) { build(:routing_consumer_group) }

      let(:subscription_group1) do
        build(:routing_subscription_group, name: "g1", topics: [routing_topic1])
      end

      let(:subscription_group2) do
        build(:routing_subscription_group, name: "g1", topics: [routing_topic2])
      end

      let(:original_manager) { Karafka::App.config.internal.connection.manager }

      before do
        # Read before the swap so `after` can restore it
        original_manager
        # The multiplexing listeners take the manager from the config when app.running
        # subscribes them
        Karafka::App.config.internal.connection.manager = manager
      end

      after { Karafka::App.config.internal.connection.manager = original_manager }

      it "expect the second listener notice to leave the scaling decision unchanged" do
        # Above the state age of the statistics fixture but below its double, so a notice
        # that would add up state ages instead of merging it would change the decision
        scale_delay = 20_000

        [subscription_group1, subscription_group2].each do |group|
          group.multiplexing.active = true
          group.multiplexing.min = 1
          group.multiplexing.max = 2
          group.multiplexing.boot = 1
          group.multiplexing.scale_delay = scale_delay
        end

        Karafka::App.stubs(
          subscription_groups: { second_consumer_group => [subscription_group1, subscription_group2] },
          assignments: { routing_topic1 => [0, 1] }
        )

        listeners = Karafka::Connection::ListenersBatch.new(jobs_queue)
        boot_listener, scaled_listener = listeners.to_a
        boot_listener.stubs(:start!).with { |*args| boot_listener_start_calls << args }
        scaled_listener.stubs(:start!).with { |*args| scaled_listener_start_calls << args }
        boot_listener.running!

        described_class.post_setup(Karafka::App.config)
        described_class.post_setup(Karafka::App.config)
        Karafka.monitor.instrument("app.running")

        manager.register(listeners)

        # One statistics event with two subscribed listeners: Manager#notice runs twice
        # with the same data, the way a second setup makes it.
        Karafka.monitor.instrument(
          "statistics.emitted",
          subscription_group_id: subscription_group1.id,
          statistics: statistics
        )

        # Past the scale delay so only the state age can keep the family from scaling
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
        manager.stubs(:monotonic_now).returns(now + (scale_delay * 3))

        manager.control

        # The boot listener started one listener of the family. The second notice of the
        # same statistics must not start the second one.
        assert_equal 1, boot_listener_start_calls.size
        assert_equal [], scaled_listener_start_calls
      end
    end
  end
end
