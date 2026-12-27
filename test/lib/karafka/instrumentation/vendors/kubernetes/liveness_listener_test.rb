# frozen_string_literal: true

require "karafka/instrumentation/vendors/kubernetes/liveness_listener"

# This is fully covered in the integration suite
describe_current do
  let(:listener) { described_class.new }

  let(:event) { {} }
  let(:pollings) { listener.instance_variable_get(:@pollings) }
  let(:consumptions) { listener.instance_variable_get(:@consumptions) }
  let(:instabilities) { listener.instance_variable_get(:@instabilities) }
  let(:join_states) { listener.instance_variable_get(:@join_states) }

  def stats_event(join_state:, sg_id: "sg1")
    { subscription_group_id: sg_id, statistics: { "cgrp" => { "join_state" => join_state } } }
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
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

      assert_equal [fiber1_id, fiber2_id].sort, pollings.keys.sort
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

      assert_equal [fiber1_id, fiber2_id].sort, consumptions.keys.sort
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
      assert_equal 2, consumptions.size

      # Only f1 clears its entry
      f1.resume
      assert_equal 1, consumptions.size
    end
  end

  describe "#on_statistics_emitted" do
    context "when join_state is steady" do
      it "does not add an entry to instabilities" do
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_empty instabilities
      end

      it "removes a pre-existing instability entry when the consumer recovers" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty instabilities

        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_empty instabilities
      end

      it "removes a pre-existing join_states entry when the consumer recovers" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty join_states

        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_empty join_states
      end
    end

    context "when join_state is non-steady" do
      it "records a start timestamp for the subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        assert_kind_of Numeric, instabilities["sg1"]
      end

      it "does not reset the start timestamp when the same non-steady state repeats" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        first_tick = instabilities["sg1"]

        sleep(0.01)
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        assert_equal first_tick, instabilities["sg1"]
      end

      it "resets the start timestamp when the non-steady state changes" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
        first_tick = instabilities["sg1"]

        sleep(0.01)
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        assert_operator instabilities["sg1"], :>, first_tick
      end

      it "tracks each subscription group independently" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-join", sg_id: "sg1"))
        listener.on_statistics_emitted(stats_event(join_state: "wait-join", sg_id: "sg2"))
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg1"))

        assert_same false, instabilities.key?("sg1")
        assert_same true, instabilities.key?("sg2")
      end
    end

    context "when statistics have no cgrp key (producer-side stats)" do
      it "ignores the event" do
        listener.on_statistics_emitted(subscription_group_id: "sg1", statistics: {})
        assert_empty instabilities
      end
    end

    context "when cgrp is present but join_state is nil" do
      it "ignores the event without starting an instability timer" do
        event = { subscription_group_id: "sg1", statistics: { "cgrp" => { "join_state" => nil } } }
        listener.on_statistics_emitted(event)
        assert_empty instabilities
      end
    end

    context "when join_state is init" do
      it "does not start an instability timer for a fresh subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty instabilities
      end

      it "clears any existing instability entry on rdkafka client reset" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty instabilities

        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty instabilities
      end

      it "clears the join_states entry on rdkafka client reset" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty join_states

        listener.on_statistics_emitted(stats_event(join_state: "init"))
        assert_empty join_states
      end
    end

    context "when join_state is wait-metadata" do
      it "does not start an instability timer for a fresh subscription group" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty instabilities
      end

      it "clears any existing instability entry so the prior timer cannot fire later" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty instabilities

        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty instabilities
      end

      it "clears the join_states entry when the consumer moves into wait-metadata" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        refute_empty join_states

        listener.on_statistics_emitted(stats_event(join_state: "wait-metadata"))
        assert_empty join_states
      end
    end

    context "when event[:statistics] is nil (defensive)" do
      it "does not raise" do
        listener.on_statistics_emitted(subscription_group_id: "sg1", statistics: nil)
        assert_empty instabilities
      end
    end
  end

  describe "#on_connection_listener_after_fetch_loop" do
    let(:sg1) { stub(id: "sg1").responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }

    before { listener.on_statistics_emitted(stats_event(join_state: "wait-join")) }

    it "clears instability tracking for the stopped subscription group" do
      listener.on_connection_listener_after_fetch_loop(subscription_group: sg1)

      assert_empty instabilities
      assert_empty join_states
    end

    it "does not affect other subscription groups" do
      listener.on_statistics_emitted(stats_event(join_state: "wait-join", sg_id: "sg2"))
      listener.on_connection_listener_after_fetch_loop(subscription_group: sg1)

      assert_equal ["sg2"], instabilities.keys
      assert_equal ["sg2"], join_states.keys
    end

    it "is a no-op when the event carries no subscription group" do
      listener.on_connection_listener_after_fetch_loop({})

      assert_equal ["sg1"], instabilities.keys
    end
  end

  describe "#healthy?" do
    context "when stability_ttl is exceeded" do
      let(:listener) { described_class.new(stability_ttl: 0) }

      it "returns false" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        assert_same false, listener.healthy?
      end
    end

    context "when stability_ttl is not exceeded" do
      it "returns true when no non-steady state is tracked" do
        assert_same true, listener.healthy?
      end

      it "returns true when join_state recovers to steady before TTL expires" do
        listener.on_statistics_emitted(stats_event(join_state: "wait-assign-call"))
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        assert_same true, listener.healthy?
      end
    end
  end

  describe "#status_body" do
    it "includes the stability_ttl_exceeded key" do
      body = listener.send(:status_body)
      assert_includes body[:errors], :stability_ttl_exceeded
    end

    it "reports false when no subscription group is stuck" do
      body = listener.send(:status_body)
      assert_same false, body[:errors][:stability_ttl_exceeded]
    end

    it "reports true when a subscription group exceeds the TTL" do
      fast_listener = described_class.new(stability_ttl: 0)
      fast_listener.on_statistics_emitted(stats_event(join_state: "wait-join"))
      body = fast_listener.send(:status_body)
      assert_same true, body[:errors][:stability_ttl_exceeded]
    end

    it "preserves the base envelope fields from BaseListener#status_body" do
      body = listener.send(:status_body)

      %i[status timestamp port process_id errors].each { |key| assert_includes body, key }
    end
  end

  describe "default stability_ttl derivation" do
    let(:stability_ttl) { listener.send(:stability_ttl) }

    def sg_with(max_poll_interval)
      group = stub(consumer_group?: true)
        .responds_like_instance_of(Karafka::Routing::ConsumerGroup)

      stub(group: group, kafka: { "max.poll.interval.ms": max_poll_interval })
        .responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
    end

    def share_sg
      group = stub(consumer_group?: false)
        .responds_like_instance_of(Karafka::Routing::ShareGroups::Group)

      stub(group: group, kafka: {}).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
    end

    context "when stability_ttl is not provided" do
      it "is not resolved at initialize time" do
        assert_nil listener.instance_variable_get(:@stability_ttl)
      end

      context "when subscription groups are available" do
        before do
          Karafka::App.stubs(:subscription_groups).returns(
            cg1: [sg_with(300_000), sg_with(900_000)],
            cg2: [sg_with(600_000)]
          )
        end

        it "derives the default as the max max.poll.interval.ms across all groups times 2" do
          assert_equal 900_000 * 2, stability_ttl
        end

        it "does not fall back to the root kafka config" do
          Karafka::Setup::DefaultsInjector.expects(:consumer_group).never
          stability_ttl
        end
      end

      context "when share groups are routed next to consumer groups" do
        before do
          Karafka::App.stubs(:subscription_groups).returns(
            cg1: [sg_with(300_000)],
            sg1: [share_sg]
          )
        end

        it "derives the default from the consumer groups only" do
          assert_equal 300_000 * 2, stability_ttl
        end
      end

      context "when only share groups are routed" do
        before { Karafka::App.stubs(:subscription_groups).returns(sg1: [share_sg]) }

        it "falls back to the root config max.poll.interval.ms times 2" do
          assert_equal 300_000 * 2, stability_ttl
        end
      end

      context "when no subscription groups are available" do
        before { Karafka::App.stubs(:subscription_groups).returns({}) }

        it "falls back to the root config max.poll.interval.ms times 2 (librdkafka default)" do
          assert_equal 300_000 * 2, stability_ttl
        end

        context "when Karafka::App.config.kafka explicitly sets max.poll.interval.ms" do
          before do
            Karafka::App.config.stubs(:kafka).returns(
              "max.poll.interval.ms": 900_000
            )
          end

          it "uses the configured value times 2" do
            assert_equal 900_000 * 2, stability_ttl
          end
        end

        context "when DefaultsInjector fills in the librdkafka default" do
          # An empty kafka config gets max.poll.interval.ms=300_000 injected by DefaultsInjector
          # which the listener then doubles.
          before { Karafka::App.config.stubs(:kafka).returns({}) }

          it "results in 600_000 ms (5 min * 2) when the user hasn't set the key" do
            assert_equal 600_000, stability_ttl
          end
        end
      end
    end

    context "when stability_ttl is explicitly provided" do
      let(:listener) { described_class.new(stability_ttl: 12_345) }

      it "uses the provided value verbatim and does not derive" do
        assert_equal 12_345, stability_ttl
      end

      it "does not consult routing or DefaultsInjector for the derivation path" do
        Karafka::App.expects(:subscription_groups).never
        Karafka::Setup::DefaultsInjector.expects(:consumer_group).never
        stability_ttl
      end
    end
  end

  describe "statistics_ttl" do
    let(:listener) { described_class.new(statistics_ttl: 1_000) }
    let(:sg1) { stub(id: "sg1").responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }
    let(:sg2) { stub(id: "sg2").responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }

    def at(ms)
      listener.stubs(:monotonic_now).returns(ms)
    end

    def loop_event(subscription_group)
      { subscription_group: subscription_group }
    end

    context "when the option is off" do
      let(:listener) { described_class.new }

      it "keeps the process healthy when statistics stop while the loop keeps ticking" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(10_000)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when statistics are fresh" do
      it "is healthy when a fetch loop tick came within the TTL after the last statistics" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(500)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when statistics are stale and the fetch loop keeps ticking" do
      it "is unhealthy when a tick came longer than the TTL after the last statistics" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same false, listener.healthy?
      end

      it "is healthy when the tick came exactly at the TTL after the last statistics" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_000)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when statistics are stale but the fetch loop does not tick after them" do
      it "is healthy because a stuck listener is covered by polling_ttl, not by this check" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(500)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        at(5_000)

        assert_same true, listener.healthy?
      end
    end

    context "when no statistics have been emitted yet" do
      it "is healthy while the fetch loop ticks" do
        at(0)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        at(5_000)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when the fetch loop has not ticked yet" do
      it "is healthy when statistics arrived but no fetch loop tick paired with them" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(5_000)

        assert_same true, listener.healthy?
      end
    end

    context "when statistics arrive again after the check tripped" do
      it "is healthy again" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        assert_same false, listener.healthy?

        at(6_000)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))

        assert_same true, listener.healthy?
      end
    end

    context "when statistics carry no cgrp" do
      it "counts them as fresh because they still prove the main thread runs" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        assert_same false, listener.healthy?

        at(2_000)
        listener.on_statistics_emitted(subscription_group_id: "sg1", statistics: {})

        assert_same true, listener.healthy?
      end
    end

    context "when the client resets while the check is tripped" do
      it "is healthy and stays healthy until fresh statistics arrive" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        assert_same false, listener.healthy?

        listener.on_client_reset(subscription_group: sg1)
        assert_same true, listener.healthy?

        at(20_000)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when the listener stops while the check is tripped" do
      it "is healthy once its fetch loop has ended" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        assert_same false, listener.healthy?

        listener.on_connection_listener_after_fetch_loop(loop_event(sg1))

        assert_same true, listener.healthy?
      end
    end

    context "when only one of two subscription groups goes stale" do
      it "stays unhealthy when the fresh subscription group is reset" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg1"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        at(1_500)
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg2"))
        listener.on_connection_listener_fetch_loop(loop_event(sg2))
        assert_same false, listener.healthy?

        listener.on_client_reset(subscription_group: sg2)

        assert_same false, listener.healthy?
      end
    end

    context "when the stale subscription group was tracked after a fresh one" do
      it "is unhealthy even though the first tracked group is healthy" do
        at(0)
        # sg1 is tracked first and stays fresh; sg2 is tracked second and goes stale
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg1"))
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg2"))
        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg2))
        at(1_500)
        listener.on_statistics_emitted(stats_event(join_state: "steady", sg_id: "sg1"))
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same false, listener.healthy?
      end
    end

    context "when only a later fetch loop tick crosses the TTL" do
      it "is unhealthy once that tick arrives, not only via the first tick after statistics" do
        at(0)
        listener.on_statistics_emitted(stats_event(join_state: "steady"))
        at(500)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))
        assert_same true, listener.healthy?

        at(1_001)
        listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same false, listener.healthy?
      end
    end

    describe "option validation" do
      it "raises on zero" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          described_class.new(statistics_ttl: 0)
        end
      end

      it "raises on a negative number" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          described_class.new(statistics_ttl: -1)
        end
      end

      it "raises on true" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          described_class.new(statistics_ttl: true)
        end
      end

      it "raises on a String" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          described_class.new(statistics_ttl: "15000")
        end
      end

      it "raises on a Float" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          described_class.new(statistics_ttl: 1_000.0)
        end
      end

      it "treats nil as off" do
        nil_listener = described_class.new(statistics_ttl: nil)
        nil_listener.stubs(:monotonic_now).returns(0)
        nil_listener.on_statistics_emitted(stats_event(join_state: "steady"))
        nil_listener.stubs(:monotonic_now).returns(10_000)
        nil_listener.on_connection_listener_fetch_loop(loop_event(sg1))

        assert_same true, nil_listener.healthy?
      end
    end
  end
end
