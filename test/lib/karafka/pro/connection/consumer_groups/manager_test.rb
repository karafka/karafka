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
  include Karafka::Core::Helpers::Time

  let(:shutdown_calls) { [] }
  let(:rescale_calls) { [] }
  let(:quieted_calls) { [] }
  # Calls of the listeners status methods, per listener and method
  let(:listener_calls) { Hash.new { |calls, key| calls[key] = [] } }

  let(:manager) { described_class.new }

  let(:statistics) { JSON.parse(fixture_file("statistics.json")) }
  let(:listener_class) { Karafka::Connection::ConsumerGroups::Listener }
  let(:listener_g11) { listener_class.new(subscription_group1, jobs_queue, nil) }
  let(:listener_g12) { listener_class.new(subscription_group2, jobs_queue, nil) }
  let(:listener_g21) { listener_class.new(subscription_group3, jobs_queue, nil) }
  let(:listener_g22) { listener_class.new(subscription_group4, jobs_queue, nil) }
  let(:routing_topic1) { build(:routing_topic) }
  let(:routing_topic2) { build(:routing_topic) }
  let(:routing_topic3) { build(:routing_topic) }
  let(:routing_topic4) { build(:routing_topic) }
  let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:app) { Karafka::App }

  let(:subscription_group1) do
    build(:routing_subscription_group, name: "g1", topics: [routing_topic1])
  end

  let(:subscription_group2) do
    build(:routing_subscription_group, name: "g1", topics: [routing_topic2])
  end

  let(:subscription_group3) do
    build(:routing_subscription_group, name: "g2", topics: [routing_topic3])
  end

  let(:subscription_group4) do
    build(:routing_subscription_group, name: "g2", topics: [routing_topic4])
  end

  let(:listeners) do
    batch = Karafka::Connection::ListenersBatch.new(nil)
    batch.instance_variable_set(:@batch, [listener_g11, listener_g12, listener_g21, listener_g22])
    batch
  end

  before do
    calls = listener_calls

    listeners.each do |listener|
      (Karafka::Connection::Status::STATES.values - %i[start!]).each do |transition|
        listener.define_singleton_method(transition) do |*args|
          calls[[self, transition]] << args
          super(*args)
        end
      end

      listener.stubs(:start!).with { |*args| calls[[listener, :start!]] << args }
    end
  end

  # @param listener [Karafka::Connection::ConsumerGroups::Listener]
  # @param transition [Symbol] status method
  # @return [Integer] how many times the given listener got this call
  def count_of(listener, transition)
    listener_calls[[listener, transition]].size
  end

  describe "#register" do
    it "expect to start all listeners if none in multiplexed mode" do
      manager.register(listeners)

      listeners.each { |listener| assert_equal 1, count_of(listener, :start!) }
    end

    context "when we operate in a non-dynamic multiplexed mode" do
      before do
        subscription_group1.multiplexing.active = true
        subscription_group1.multiplexing.min = 2
        subscription_group1.multiplexing.max = 2
        subscription_group1.multiplexing.boot = 2
      end

      it "expect to start all listeners" do
        manager.register(listeners)

        listeners.each { |listener| assert_equal 1, count_of(listener, :start!) }
      end
    end

    context "when we operate in a dynamic multiplexed mode" do
      before do
        subscription_group1.multiplexing.active = true
        subscription_group1.multiplexing.min = 1
        subscription_group1.multiplexing.max = 2
        subscription_group1.multiplexing.boot = 1

        manager.register(listeners)
      end

      it "expect to start all non-dynamic" do
        assert_equal 1, count_of(listener_g21, :start!)
        assert_equal 1, count_of(listener_g22, :start!)
      end

      it "expect to start boot dynamic" do
        assert_equal 1, count_of(listener_g11, :start!)
        assert_equal 0, count_of(listener_g12, :start!)
      end
    end
  end

  describe "#notice" do
    let(:changes) { manager.instance_variable_get(:@changes) }
    let(:details) { changes.values.first }
    let(:started_at) { monotonic_now }

    before do
      started_at
      manager.register(listeners)
    end

    context "when notice was used" do
      before { manager.notice(subscription_group1.id, statistics) }

      it { assert_equal 13_995, details[:state_age] }
      it { assert_equal "steady", details[:join_state] }
      it { assert_equal "up", details[:state] }
      it { assert_includes started_at..monotonic_now, details[:changed_at] }
    end
  end

  describe "#control" do
    before { app.stubs(:done?).returns(done) }

    context "when processing is done" do
      let(:done) { true }

      it "expect to run shutdown" do
        manager.stubs(:shutdown).with { |*args| shutdown_calls << args }
        manager.control
        assert_equal 1, shutdown_calls.size
      end
    end

    context "when processing is not done" do
      let(:done) { false }

      it "expect to run rescale" do
        manager.stubs(:rescale).with { |*args| rescale_calls << args }
        manager.control
        assert_equal 1, rescale_calls.size
      end
    end
  end

  describe "#shutdown" do
    let(:quiet) { false }

    before do
      listener_g11.running!
      listener_g21.running!

      manager.register(listeners)

      app.stubs(
        done?: true,
        quiet?: quiet
      )
    end

    context "when under quiet" do
      before do
        app.stubs(:done?).returns(true)
        app.stubs(:quieting?).returns(true)
        app.stubs(:quieted!).with { |*args| quieted_calls << args }.returns(true)
      end

      context "when it just started" do
        before { manager.control }

        it { assert_equal 1, count_of(listener_g11, :quiet!) }
        it { assert_equal 1, count_of(listener_g21, :quiet!) }
        it { assert_equal 0, count_of(listener_g12, :quiet!) }
        it { assert_equal 0, count_of(listener_g22, :quiet!) }
      end

      context "when not all listeners are quieted" do
        it "expect not to switch process to quiet" do
          manager.control

          assert_equal [], quieted_calls
        end
      end

      context "when all listeners are quieted" do
        before do
          app.stubs(:quiet?).returns(true)

          manager.control
          listeners.each(&:quieted!)
          manager.control
        end

        it "expect to switch whole process to quieted" do
          assert_equal 1, quieted_calls.size
        end

        it "expect not to move them forward to stopping" do
          listeners.each do |listener|
            assert_equal 0, count_of(listener, :stop!)
          end
        end
      end
    end

    context "when stopping" do
      before do
        app.stubs(:done?).returns(true)
        app.stubs(:quieting?).returns(true)
        app.stubs(:quieted!).with { |*args| quieted_calls << args }.returns(true)
        app.stubs(:quiet?).returns(false)
      end

      context "when it just started" do
        before { manager.control }

        it { assert_equal 1, count_of(listener_g11, :quiet!) }
        it { assert_equal 1, count_of(listener_g21, :quiet!) }
        it { assert_equal 0, count_of(listener_g12, :quiet!) }
        it { assert_equal 0, count_of(listener_g22, :quiet!) }
      end

      context "when not all listeners are quieted" do
        it "expect not to switch process to quiet" do
          manager.control

          assert_equal [], quieted_calls
        end
      end

      context "when all listeners are quieted" do
        before do
          app.stubs(:quiet?).returns(false)

          manager.control
          listeners.each(&:quieted!)
          manager.control
        end

        it "expect to switch whole process to quieted" do
          assert_equal 1, quieted_calls.size
        end

        it "expect to move them forward to stopping" do
          listeners.each { |listener| assert_equal 1, count_of(listener, :stop!) }
        end
      end

      context "when all listeners are stopped" do
        before do
          app.stubs(:quiet?).returns(false)

          manager.control
          listeners.each(&:stopped!)
          manager.control
        end

        it "expect to move them forward to stopping" do
          listeners.each { |listener| assert_equal 2, count_of(listener, :stopped!) }
        end
      end
    end
  end

  describe "#scale_down" do
    let(:done) { false }
    let(:assignments) { {} }

    # Ignore scale up scenario completely in this scope
    before do
      app.stubs(:assignments).returns(assignments)
      manager.stubs(:scale_up)
      manager.register(listeners)
      manager.notice(routing_topic1.subscription_group.id, statistics)
    end

    context "when there are no assignments" do
      before { manager.control }

      it do
        listeners.each do |listener|
          assert_equal 0, count_of(listener, :stop!)
        end
      end
    end

    context "when there are assignments that are maxed out and active but one with partition" do
      let(:assignments) { { routing_topic1 => [0] } }

      context "when multiplexing is off for this group" do
        before do
          subscription_group1.multiplexing.active = false
          manager.control
        end

        it "expect not to downscale" do
          listeners.each do |listener|
            assert_equal 0, count_of(listener, :stop!)
          end
        end
      end

      context "when multiplexing is on but not in dynamic mode" do
        before do
          subscription_group1.multiplexing.active = true
          subscription_group1.multiplexing.min = 5
          subscription_group1.multiplexing.max = 5
          manager.control
        end

        it "expect not to downscale" do
          listeners.each do |listener|
            assert_equal 0, count_of(listener, :stop!)
          end
        end
      end

      context "when multiplexing is on and in a dynamic mode and we could downscale" do
        before do
          subscription_group1.multiplexing.scale_delay = 0
          subscription_group1.multiplexing.active = true
          subscription_group1.multiplexing.min = 1
          subscription_group1.multiplexing.max = 5
          listeners.each(&:running!)

          listeners.each do |listener|
            manager.notice(listener.subscription_group.id, statistics)
          end

          manager.control
        end

        it "expect to downscale one listener out of stable group" do
          listeners.each.with_index do |listener, i|
            if i == 1
              assert_equal 1, count_of(listener, :stop!)
            else
              assert_equal 0, count_of(listener, :stop!)
            end
          end
        end
      end
    end
  end

  describe "#scale_up" do
    let(:done) { false }
    let(:assignments) { {} }

    # Ignore scale down scenario completely in this scope
    before do
      app.stubs(:assignments).returns(assignments)
      manager.stubs(:scale_down)
      manager.register(listeners)
      manager.notice(routing_topic1.subscription_group.id, statistics)
    end

    context "when there are no assignments" do
      before { manager.control }

      it do
        listeners.each do |listener|
          assert_equal 0, count_of(listener, :stop!)
        end
      end
    end

    context "when there are assignments that are maxed out and active with many partitions" do
      let(:assignments) { { routing_topic1 => [0, 1, 2] } }

      context "when multiplexing is off for this group" do
        before do
          subscription_group1.multiplexing.active = false
          manager.control
        end

        it "expect not to upscale" do
          listeners.each { |listener| assert_equal 1, count_of(listener, :start!) }
        end
      end

      context "when multiplexing is on but not in dynamic mode" do
        before do
          subscription_group1.multiplexing.active = true
          subscription_group1.multiplexing.min = 5
          subscription_group1.multiplexing.max = 5
          manager.control
        end

        it "expect not to upscale" do
          listeners.each { |listener| assert_equal 1, count_of(listener, :start!) }
        end
      end

      context "when multiplexing is on and in a dynamic mode and we could upscale" do
        before do
          subscription_group1.multiplexing.scale_delay = 0
          subscription_group1.multiplexing.active = true
          subscription_group1.multiplexing.min = 1
          subscription_group1.multiplexing.max = 5
          listener_g11.running!
          listener_g12.stopped!
          manager.control
        end

        it "expect to upscale one listener out of stable group" do
          listeners.each.with_index do |listener, i|
            if i == 1
              assert_equal 2, count_of(listener, :start!)
            else
              assert_equal 1, count_of(listener, :start!)
            end
          end
        end
      end
    end
  end

  # With KIP-848 (group.protocol=consumer), a healthy listener that never gets an assignment stays
  # in the "init" join state with a rebalance age of 0 and should not block scaling
  describe "unassigned KIP-848 listeners" do
    def now
      1_000_000
    end

    def change
      manager.instance_variable_get(:@changes)[subscription_group2.id]
    end

    # Overridden in contexts that need a slightly different cgrp state
    def cgrp_overrides
      {}
    end

    # What librdkafka reports for a healthy member that the broker never assigned anything to
    def unassigned_statistics
      statistics.dup.tap do |stats|
        stats["cgrp"] = stats["cgrp"].merge(
          "state" => "up",
          "join_state" => "init",
          "rebalance_age" => 0,
          "assignment_size" => 0
        ).merge(cgrp_overrides)
      end
    end

    def use_consumer_protocol(subscription_group)
      kafka = subscription_group.kafka.merge("group.protocol": "consumer")
      subscription_group.stubs(:kafka).returns(kafka)
    end

    before { manager.stubs(:monotonic_now).returns(now) }

    describe "#notice" do
      context "when the group uses the consumer protocol" do
        before do
          use_consumer_protocol(subscription_group2)
          manager.register(listeners)
          manager.notice(subscription_group2.id, unassigned_statistics)
        end

        it { assert_same true, change[:unassigned] }
        it { assert_equal now, change[:join_state_changed_at] }

        it "expect to measure state age from the time spent in init, not rebalance age" do
          assert_equal 0, change[:state_age]

          manager.stubs(:monotonic_now).returns(now + 5_000)
          manager.notice(subscription_group2.id, unassigned_statistics)

          assert_equal 5_000, change[:state_age]
        end

        it "expect to cap the state age with other ages" do
          manager.stubs(:monotonic_now).returns(now + 50_000_000)
          manager.notice(subscription_group2.id, unassigned_statistics)

          assert_equal unassigned_statistics["cgrp"]["stateage"], change[:state_age]
        end

        it "expect not to reset the init timer when join state does not change" do
          manager.stubs(:monotonic_now).returns(now + 5_000)
          manager.notice(subscription_group2.id, unassigned_statistics)

          assert_equal now, change[:join_state_changed_at]
        end

        it "expect to reset the init timer when join state changes" do
          manager.stubs(:monotonic_now).returns(now + 5_000)
          manager.notice(subscription_group2.id, statistics)
          manager.stubs(:monotonic_now).returns(now + 6_000)
          manager.notice(subscription_group2.id, unassigned_statistics)

          assert_equal now + 6_000, change[:join_state_changed_at]
          assert_equal 0, change[:state_age]
        end

        it "expect to stop being unassigned once it gets an assignment" do
          manager.notice(subscription_group2.id, statistics)

          assert_same false, change[:unassigned]
          assert_equal 13_995, change[:state_age]
        end
      end

      context "when the group uses the consumer protocol but has an assignment" do
        def cgrp_overrides
          { "assignment_size" => 1 }
        end

        before do
          use_consumer_protocol(subscription_group2)
          manager.register(listeners)
          manager.notice(subscription_group2.id, unassigned_statistics)
        end

        it { assert_same false, change[:unassigned] }
        it { assert_equal 0, change[:state_age] }
      end

      context "when the group uses the consumer protocol but its state is not up" do
        def cgrp_overrides
          { "state" => "wait-coord" }
        end

        before do
          use_consumer_protocol(subscription_group2)
          manager.register(listeners)
          manager.notice(subscription_group2.id, unassigned_statistics)
        end

        it { assert_same false, change[:unassigned] }
      end

      context "when the group uses the consumer protocol but is not in init" do
        def cgrp_overrides
          { "join_state" => "wait-join" }
        end

        before do
          use_consumer_protocol(subscription_group2)
          manager.register(listeners)
          manager.notice(subscription_group2.id, unassigned_statistics)
        end

        it { assert_same false, change[:unassigned] }
      end

      context "when the group uses the classic protocol" do
        before do
          manager.register(listeners)
          manager.stubs(:monotonic_now).returns(now + 5_000)
          manager.notice(subscription_group2.id, unassigned_statistics)
        end

        it { assert_same false, change[:unassigned] }
        it { assert_equal 0, change[:state_age] }
      end
    end

    describe "scaling" do
      let(:listener_g13) { listener_class.new(subscription_group5, jobs_queue, nil) }

      let(:subscription_group5) do
        build(:routing_subscription_group, name: "g1", topics: [build(:routing_topic)])
      end

      let(:listeners) do
        batch = Karafka::Connection::ListenersBatch.new(nil)
        batch.instance_variable_set(
          :@batch,
          [listener_g11, listener_g12, listener_g13, listener_g21, listener_g22]
        )
        batch
      end

      def scale_delay
        1_000
      end

      before do
        app.stubs(done?: false, assignments: assignments)

        subscription_group1.multiplexing.scale_delay = scale_delay
        subscription_group1.multiplexing.active = true
        subscription_group1.multiplexing.min = 1
        subscription_group1.multiplexing.max = 5
        # Boots g11 and g12 only, so g13 is the one available for an upscale
        subscription_group1.multiplexing.boot = 2
      end

      # Registers the listeners and runs one control loop with g11 steady and g12 in the given
      # state for the given time
      def control_with(g12_statistics, elapsed)
        manager.register(listeners)

        listener_g11.running!
        listener_g12.running!
        listener_g13.stopped!

        manager.notice(subscription_group1.id, statistics)
        manager.notice(subscription_group2.id, g12_statistics)

        manager.stubs(:monotonic_now).returns(now + elapsed)
        manager.notice(subscription_group2.id, g12_statistics)
        manager.control
      end

      context "when upscaling with an unassigned consumer protocol listener" do
        def assignments
          { routing_topic1 => [0, 1, 2] }
        end

        before { manager.stubs(:scale_down) }

        context "when it has been unassigned for at least the scale delay" do
          before do
            use_consumer_protocol(subscription_group2)
            control_with(unassigned_statistics, scale_delay)
          end

          it { assert_equal 1, count_of(listener_g13, :start!) }
        end

        context "when it has been unassigned for less than the scale delay" do
          before do
            use_consumer_protocol(subscription_group2)
            control_with(unassigned_statistics, scale_delay - 1)
          end

          it { assert_equal 0, count_of(listener_g13, :start!) }
        end

        context "when the group uses the classic protocol" do
          before { control_with(unassigned_statistics, scale_delay) }

          it { assert_equal 0, count_of(listener_g13, :start!) }
        end
      end

      context "when downscaling with an unassigned consumer protocol listener" do
        def assignments
          { routing_topic1 => [0] }
        end

        before { manager.stubs(:scale_up) }

        context "when it has been unassigned for at least the scale delay" do
          before do
            use_consumer_protocol(subscription_group2)
            control_with(unassigned_statistics, scale_delay)
          end

          it { assert_equal 0, count_of(listener_g11, :stop!) }
          it { assert_equal 1, count_of(listener_g12, :stop!) }
        end

        context "when it has been unassigned for less than the scale delay" do
          before do
            use_consumer_protocol(subscription_group2)
            control_with(unassigned_statistics, scale_delay - 1)
          end

          it { assert_equal 0, count_of(listener_g12, :stop!) }
        end

        context "when the group uses the classic protocol" do
          before { control_with(unassigned_statistics, scale_delay) }

          it { assert_equal 0, count_of(listener_g12, :stop!) }
        end
      end
    end
  end

  describe "restarted listeners" do
    let(:now) { 1_000_000 }
    let(:scale_delay) { 1_000 }
    let(:assignments) { { routing_topic1 => [0] } }

    before do
      app.stubs(:done?).returns(false)
      app.stubs(:assignments).returns(assignments)
      manager.stubs(:monotonic_now).returns(now)

      subscription_group1.multiplexing.scale_delay = scale_delay
      subscription_group1.multiplexing.active = true
      subscription_group1.multiplexing.min = 1
      subscription_group1.multiplexing.max = 2
      subscription_group1.multiplexing.boot = 2

      manager.register(listeners)
      listener_g11.running!
      listener_g12.running!

      manager.notice(subscription_group1.id, statistics)
      manager.notice(subscription_group2.id, statistics)

      manager.stubs(:monotonic_now).returns(now + scale_delay)
      manager.control
      listener_g12.stopped!

      # The outer stub still collects the call
      listener_g12.stubs(:start!).with { |*| listener_g12.stubs(:active?).returns(true) }

      assignments[routing_topic1] = [0, 1]
      manager.control
    end

    it { assert_equal 1, count_of(listener_g12, :stop!) }
    # Once on boot and once on the upscale
    it { assert_equal 2, count_of(listener_g12, :start!) }

    context "when it did not report fresh statistics yet" do
      before do
        assignments[routing_topic1] = [0]
        manager.stubs(:monotonic_now).returns(now + (scale_delay * 10))
        manager.control
      end

      it "expect not to scale it down on its previous consumer statistics" do
        assert_equal 1, count_of(listener_g12, :stop!)
      end
    end

    context "when it reported statistics within the scale delay of the restart" do
      before do
        assignments[routing_topic1] = [0]
        manager.notice(subscription_group2.id, statistics)
        manager.control
      end

      it "expect not to scale it down before the scale delay passes" do
        assert_equal 1, count_of(listener_g12, :stop!)
      end
    end

    context "when it reported fresh statistics and still has no assignment" do
      before do
        assignments[routing_topic1] = [0]
        manager.stubs(:monotonic_now).returns(now + (scale_delay * 10))
        manager.notice(subscription_group2.id, statistics)
        manager.control
      end

      it "expect to scale it down" do
        assert_equal 2, count_of(listener_g12, :stop!)
      end
    end
  end

  describe "same-named subscription groups of two consumer groups" do
    let(:done) { false }
    let(:assignments) { {} }
    let(:family_a) { listeners.first(3) }
    let(:family_b) { listeners.to_a.last(3) }

    let(:listeners) do
      groups = %w[group-a group-b].to_h do |group_name|
        group = build(:routing_consumer_group, name: group_name)
        [group, build_family(group)]
      end

      app.stubs(:subscription_groups).returns(groups)
      Karafka::Connection::ListenersBatch.new(jobs_queue)
    end

    before { app.stubs(done?: done, assignments: assignments) }

    # @param group [Karafka::Routing::ConsumerGroup]
    # @return [Array<Karafka::Routing::SubscriptionGroup>] 3 subscription groups of the same name
    def build_family(group)
      Array.new(3) do
        topic = build(:routing_topic, group: group)
        build(:routing_subscription_group, name: "mx", topics: [topic])
      end
    end

    # @param family [Array<Karafka::Connection::ConsumerGroups::Listener>]
    # @param min [Integer]
    # @param max [Integer]
    # @param boot [Integer]
    def multiplex(family, min:, max:, boot:)
      family.each do |listener|
        multiplexing = listener.subscription_group.multiplexing
        multiplexing.active = true
        multiplexing.min = min
        multiplexing.max = max
        multiplexing.boot = boot
        multiplexing.scale_delay = 0
      end
    end

    # Registers all the listeners and brings the given ones to a running and stable state
    # @param running [Array<Karafka::Connection::ConsumerGroups::Listener>]
    def register_with(running)
      manager.register(listeners)

      running.each do |listener|
        listener.running!
        manager.notice(listener.subscription_group.id, statistics)
      end
    end

    # @param listener [Karafka::Connection::ConsumerGroups::Listener]
    # @return [Karafka::Routing::Topic] topic this listener subscribes to
    def topic_of(listener)
      listener.subscription_group.topics.first
    end

    # @param family [Array<Karafka::Connection::ConsumerGroups::Listener>]
    # @param transition [Symbol] status method
    # @return [Array<Integer>] how many times each listener of the family got this call
    def counts_of(family, transition)
      family.map { |listener| count_of(listener, transition) }
    end

    describe "#register" do
      context "when both are dynamic" do
        before do
          multiplex(family_a, min: 1, max: 3, boot: 1)
          multiplex(family_b, min: 1, max: 3, boot: 2)
          manager.register(listeners)
        end

        it "expect each to start its own boot set" do
          assert_equal [1, 0, 0], counts_of(family_a, :start!)
          assert_equal [1, 1, 0], counts_of(family_b, :start!)
        end
      end

      context "when the first is dynamic and the second is static" do
        before do
          multiplex(family_a, min: 1, max: 3, boot: 1)
          multiplex(family_b, min: 3, max: 3, boot: 3)
          manager.register(listeners)
        end

        it "expect each to follow its own config" do
          assert_equal [1, 0, 0], counts_of(family_a, :start!)
          assert_equal [1, 1, 1], counts_of(family_b, :start!)
        end
      end

      context "when the first is static and the second is dynamic" do
        before do
          multiplex(family_a, min: 3, max: 3, boot: 3)
          multiplex(family_b, min: 1, max: 3, boot: 1)
          manager.register(listeners)
        end

        it "expect each to follow its own config" do
          assert_equal [1, 1, 1], counts_of(family_a, :start!)
          assert_equal [1, 0, 0], counts_of(family_b, :start!)
        end
      end
    end

    describe "#scale_up" do
      before { manager.stubs(:scale_down) }

      context "when only the second has an assignment with many partitions" do
        let(:assignments) { { topic_of(family_a[0]) => [0], topic_of(family_b[0]) => [0, 1] } }

        before do
          multiplex(family_a, min: 1, max: 3, boot: 1)
          multiplex(family_b, min: 1, max: 3, boot: 1)
          register_with([family_a[0], family_b[0]])
          manager.control
        end

        it "expect to upscale only the second" do
          assert_equal [1, 0, 0], counts_of(family_a, :start!)
          assert_equal [1, 1, 0], counts_of(family_b, :start!)
        end
      end

      context "when both have many partitions but the first is at its max" do
        let(:assignments) { { topic_of(family_a[0]) => [0, 1], topic_of(family_b[0]) => [0, 1] } }

        before do
          multiplex(family_a, min: 1, max: 2, boot: 2)
          multiplex(family_b, min: 1, max: 3, boot: 2)
          register_with(family_a.first(2) + family_b.first(2))
          manager.control
        end

        it "expect to upscale only the one below its own max" do
          assert_equal [1, 1, 0], counts_of(family_a, :start!)
          assert_equal [1, 1, 1], counts_of(family_b, :start!)
        end
      end
    end

    describe "#scale_down" do
      let(:assignments) { { topic_of(family_a[0]) => [0], topic_of(family_b[0]) => [0] } }

      before do
        manager.stubs(:scale_up)
        multiplex(family_a, min: 2, max: 3, boot: 2)
        multiplex(family_b, min: 1, max: 3, boot: 2)
        register_with(family_a.first(2) + family_b.first(2))
        manager.control
      end

      it "expect to downscale only the one above its own min" do
        assert_equal [0, 0, 0], counts_of(family_a, :stop!)
        assert_equal [0, 1, 0], counts_of(family_b, :stop!)
      end
    end

    describe "#shutdown" do
      let(:done) { true }

      before do
        app.stubs(quieting?: false, quiet?: false)
        multiplex(family_a, min: 1, max: 3, boot: 1)
        multiplex(family_b, min: 1, max: 3, boot: 1)
        register_with([family_a[0], family_b[0]])

        manager.control
        family_a[0].quieted!
        manager.control
      end

      it "expect to stop the first without waiting for the second" do
        assert_equal [1, 0, 0], counts_of(family_a, :stop!)
        assert_equal [0, 0, 0], counts_of(family_b, :stop!)
      end

      it "expect to stop the second when it becomes quiet after the first was stopped" do
        family_a[0].stopped!
        family_b[0].quieted!
        manager.control

        assert_equal [1, 0, 0], counts_of(family_b, :stop!)
      end
    end
  end
end
