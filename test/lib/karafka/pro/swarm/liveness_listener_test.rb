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
  let(:healthy_calls) { [] }
  let(:exit_calls) { [] }
  let(:rss_mb_linux_calls) { [] }
  let(:rss_mb_macos_calls) { [] }

  let(:listener) do
    described_class.new(
      memory_limit: memory_limit,
      consuming_ttl: consuming_ttl,
      polling_ttl: polling_ttl
    )
  end

  let(:memory_limit) { Float::INFINITY }
  let(:consuming_ttl) { 5 * 60 * 1000 }
  let(:polling_ttl) { 5 * 60 * 1000 }
  let(:event) { {} }
  let(:node) { build(:swarm_node) }
  let(:listener_memory_limit) { listener.instance_variable_get(:@memory_limit) }
  let(:listener_consuming_ttl) { listener.instance_variable_get(:@consuming_ttl) }
  let(:listener_polling_ttl) { listener.instance_variable_get(:@polling_ttl) }
  let(:listener_pollings) { listener.instance_variable_get(:@pollings) }
  let(:listener_consumptions) { listener.instance_variable_get(:@consumptions) }
  let(:listener_instabilities) { listener.instance_variable_get(:@instabilities) }
  let(:listener_join_states) { listener.instance_variable_get(:@join_states) }

  def stats_event(join_state:, sg_id: "sg1")
    { subscription_group_id: sg_id, statistics: { "cgrp" => { "join_state" => join_state } } }
  end

  before do
    listener.stubs(:node).returns(node)
    node.stubs(:healthy).with { |*args| healthy_calls << args }
    node.stubs(:unhealthy)
    node.stubs(:orphaned?).returns(false)
  end

  describe "#initialize" do
    it "sets the memory_limit, consuming_ttl, and polling_ttl with provided values" do
      assert_equal memory_limit, listener_memory_limit
      assert_equal consuming_ttl, listener_consuming_ttl
      assert_equal polling_ttl, listener_polling_ttl
    end

    it "initializes instabilities as an empty hash" do
      assert_equal({}, listener_instabilities)
    end
  end

  describe "#on_connection_listener_fetch_loop" do
    it "marks a polling tick" do
      before = listener_pollings.size
      listener.on_connection_listener_fetch_loop(event)

      assert_equal before + 1, listener_pollings.size
    end
  end

  # Example for consume event, similar approach for revoke, shutting_down, and tick
  describe "#on_consumer_consume" do
    it "marks a consumption tick" do
      before = listener_consumptions.size
      listener.on_consumer_consume(event)

      assert_equal before + 1, listener_consumptions.size
    end
  end

  describe "#on_error_occurred" do
    it "clears consumption and polling ticks" do
      # Set up initial state
      listener.on_connection_listener_fetch_loop(event)
      listener.on_consumer_consume(event)

      refute_empty listener_pollings
      refute_empty listener_consumptions

      listener.on_error_occurred(event)

      assert_empty listener_pollings
      assert_empty listener_consumptions
    end
  end

  describe "#on_client_events_poll" do
    it "reports healthy status" do
      listener.on_client_events_poll(event)
      assert_equal 1, healthy_calls.size
    end

    context "when node becomes orphaned" do
      before do
        node.stubs(:orphaned?).returns(true)
        Kernel.stubs(:exit!).with { |*args| exit_calls << args }
      end

      it "exits with orphaned exit code" do
        listener.on_client_events_poll(event)
        assert_equal [[3]], exit_calls
      end
    end
  end

  describe "#on_connection_listener_before_fetch_loop" do
    it "reports healthy status" do
      listener.on_connection_listener_before_fetch_loop(event)
      assert_equal 1, healthy_calls.size
    end
  end

  describe "fiber-safety" do
    it "tracks polling timestamps independently per fiber" do
      fiber1_id = nil
      fiber2_id = nil

      f1 = Fiber.new do
        fiber1_id = Fiber.current.object_id
        listener.on_connection_listener_fetch_loop(event)
      end

      f2 = Fiber.new do
        fiber2_id = Fiber.current.object_id
        listener.on_connection_listener_fetch_loop(event)
      end

      f1.resume
      f2.resume

      assert_equal [fiber1_id, fiber2_id].sort, listener_pollings.keys.sort
    end

    it "tracks consumption timestamps independently per fiber" do
      fiber1_id = nil
      fiber2_id = nil

      f1 = Fiber.new do
        fiber1_id = Fiber.current.object_id
        listener.on_consumer_consume(event)
      end

      f2 = Fiber.new do
        fiber2_id = Fiber.current.object_id
        listener.on_consumer_consume(event)
      end

      f1.resume
      f2.resume

      assert_equal [fiber1_id, fiber2_id].sort, listener_consumptions.keys.sort
    end

    it "clearing in one fiber does not remove the other fibers timestamp" do
      f1 = Fiber.new do
        listener.on_consumer_consume(event)
        Fiber.yield
        listener.on_consumer_consumed(event)
      end

      f2 = Fiber.new do
        listener.on_consumer_consume(event)
      end

      # Both fibers mark consumption
      f1.resume
      f2.resume
      assert_equal 2, listener_consumptions.size

      # Only f1 clears its entry
      f1.resume
      assert_equal 1, listener_consumptions.size
    end
  end

  describe "#on_statistics_emitted" do
    context "when join_state is steady" do
      it "clears any existing non-steady tracking for that subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_instabilities

        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_empty listener_instabilities
      end

      it "clears the join_states entry when the consumer recovers" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_join_states

        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_empty listener_join_states
      end
    end

    context "when join_state is non-steady" do
      it "records when the group first became non-steady" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        assert_kind_of Numeric, listener_instabilities["sg1"]
      end

      it "does not reset the start time when the same non-steady state repeats" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        first_tick = listener_instabilities["sg1"]

        sleep(0.01)
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        assert_equal first_tick, listener_instabilities["sg1"]
      end

      it "resets the start time when the non-steady state changes" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        first_tick = listener_instabilities["sg1"]

        sleep(0.01)
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        assert_operator listener_instabilities["sg1"], :>, first_tick
      end
    end

    context "when statistics have no cgrp key" do
      it "ignores the event" do
        event_without_cgrp = { subscription_group_id: "sg1", statistics: {} }
        listener.on_statistics_emitted(event_without_cgrp)
        assert_empty listener_instabilities
      end
    end

    context "when cgrp is present but join_state is nil" do
      it "ignores the event without starting an instability timer" do
        event = { subscription_group_id: "sg1", statistics: { "cgrp" => { "join_state" => nil } } }
        listener.on_statistics_emitted(event)
        assert_empty listener_instabilities
      end
    end

    context "when join_state is init" do
      it "does not start an instability timer for a fresh subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty listener_instabilities
      end

      it "clears any existing instability entry on rdkafka client reset" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_instabilities

        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty listener_instabilities
      end

      it "clears the join_states entry on rdkafka client reset" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_join_states

        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty listener_join_states
      end
    end

    context "when join_state is wait-metadata" do
      it "does not start an instability timer for a fresh subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty listener_instabilities
      end

      it "clears any existing instability entry so the prior timer cannot fire later" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_instabilities

        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty listener_instabilities
      end

      it "clears the join_states entry when the consumer moves into wait-metadata" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty listener_join_states

        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty listener_join_states
      end
    end

    context "when event[:statistics] is nil (defensive)" do
      it "does not raise" do
        listener.on_statistics_emitted(subscription_group_id: "sg1", statistics: nil)
        assert_empty listener_instabilities
      end
    end
  end

  describe "#on_connection_listener_after_fetch_loop" do
    let(:sg1) { stub(id: "sg1").responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }

    before { listener.on_statistics_emitted(stats_event(join_state: "wait-join")) }

    it "clears instability tracking for the stopped subscription group" do
      listener.on_connection_listener_after_fetch_loop(subscription_group: sg1)

      assert_empty listener_instabilities
      assert_empty listener_join_states
    end

    it "does not affect other subscription groups" do
      listener.on_statistics_emitted(stats_event(join_state: "wait-join", sg_id: "sg2"))
      listener.on_connection_listener_after_fetch_loop(subscription_group: sg1)

      assert_equal ["sg2"], listener_instabilities.keys
      assert_equal ["sg2"], listener_join_states.keys
    end

    it "is a no-op when the event carries no subscription group" do
      listener.on_connection_listener_after_fetch_loop({})

      assert_equal ["sg1"], listener_instabilities.keys
    end
  end

  describe "#status" do
    context "when stability_ttl is exceeded" do
      let(:listener) do
        described_class.new(
          memory_limit: memory_limit,
          consuming_ttl: consuming_ttl,
          polling_ttl: polling_ttl,
          stability_ttl: 0
        )
      end

      before { listener.stubs(:node).returns(node) }

      it "returns status code 4" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        assert_equal 4, listener.send(:status)
      end
    end

    context "when nothing is exceeded" do
      it "returns 0" do
        assert_equal 0, listener.send(:status)
      end
    end
  end

  describe "default stability_ttl derivation" do
    # The outer `before` accesses `listener`, which would memoize it before any per-example
    # config stubs apply. We use a separate `fresh_listener` let so it is realized lazily
    # in the it block (after any inner-context `before` stubs run).
    let(:fresh_listener) do
      described_class.new(
        memory_limit: memory_limit,
        consuming_ttl: consuming_ttl,
        polling_ttl: polling_ttl,
        **provided_stability_ttl_kwarg
      )
    end
    let(:provided_stability_ttl_kwarg) { {} }
    let(:fresh_listener_stability_ttl) { fresh_listener.send(:stability_ttl) }

    def sg_with(max_poll_interval)
      stub(kafka: { "max.poll.interval.ms": max_poll_interval }).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
    end

    context "when stability_ttl is not provided" do
      it "is not resolved at initialize time" do
        assert_nil fresh_listener.instance_variable_get(:@stability_ttl)
      end

      context "when subscription groups are available" do
        before do
          Karafka::App.stubs(:subscription_groups).returns(cg1: [sg_with(300_000), sg_with(900_000)],
            cg2: [sg_with(600_000)])
        end

        it "derives the default as the max max.poll.interval.ms across all groups times 2" do
          assert_equal 900_000 * 2, fresh_listener_stability_ttl
        end

        it "does not fall back to the root kafka config" do
          Karafka::Setup::DefaultsInjector.expects(:consumer_group).never
          fresh_listener_stability_ttl
        end
      end

      context "when no subscription groups are available" do
        before { Karafka::App.stubs(:subscription_groups).returns({}) }

        it "falls back to the root config max.poll.interval.ms times 2 (librdkafka default)" do
          assert_equal 300_000 * 2, fresh_listener_stability_ttl
        end

        context "when Karafka::App.config.kafka explicitly sets max.poll.interval.ms" do
          before do
            Karafka::App.config.stubs(:kafka).returns("max.poll.interval.ms": 900_000)
          end

          it "uses the configured value times 2" do
            assert_equal 900_000 * 2, fresh_listener_stability_ttl
          end
        end

        context "when DefaultsInjector fills in the librdkafka default" do
          before { Karafka::App.config.stubs(:kafka).returns({}) }

          it "results in 600_000 ms (5 min * 2) when the user hasn't set the key" do
            assert_equal 600_000, fresh_listener_stability_ttl
          end
        end
      end
    end

    context "when stability_ttl is explicitly provided" do
      let(:provided_stability_ttl_kwarg) { { stability_ttl: 12_345 } }

      it "uses the provided value verbatim and does not derive" do
        assert_equal 12_345, fresh_listener_stability_ttl
      end

      it "does not consult routing or DefaultsInjector for the derivation path" do
        Karafka::App.expects(:subscription_groups).never
        Karafka::Setup::DefaultsInjector.expects(:consumer_group).never
        fresh_listener_stability_ttl
      end
    end
  end

  describe "#rss_mb" do
    it "delegates to platform-specific method based on RUBY_PLATFORM" do
      listener.stubs(:rss_mb_linux).with { |*args| rss_mb_linux_calls << args }.returns(50)
      listener.stubs(:rss_mb_macos).with { |*args| rss_mb_macos_calls << args }.returns(60)

      if RUBY_PLATFORM.include?("linux")
        assert_equal 50, listener.send(:rss_mb)
        assert_equal 1, rss_mb_linux_calls.size
      else
        assert_equal 60, listener.send(:rss_mb)
        assert_equal 1, rss_mb_macos_calls.size
      end
    end
  end
end
