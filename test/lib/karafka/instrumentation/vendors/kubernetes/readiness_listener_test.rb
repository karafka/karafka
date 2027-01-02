# frozen_string_literal: true

require "karafka/instrumentation/vendors/kubernetes/readiness_listener"

describe_current do
  let(:listener) { described_class.new }

  let(:polled_groups) { listener.instance_variable_get(:@polled_groups) }

  # A `connection.listener.fetch_loop` event carries the subscription group that polled.
  def fetch_loop_event(group_id)
    build_event(build_subscription_group(group_id))
  end

  # @param subscription_group [Karafka::Routing::SubscriptionGroup, nil]
  # @return [Karafka::Core::Monitoring::Event]
  def build_event(subscription_group)
    Karafka::Core::Monitoring::Event.new(
      "connection.listener.fetch_loop",
      { subscription_group: subscription_group }
    )
  end

  def build_subscription_group(group_id)
    stub(id: group_id).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
  end

  # Stub the server listeners the gate resolves the expected subscription groups from.
  def stub_listeners(active: [], inactive: [])
    listeners = active.map { |group_id| build_listener(group_id, true) }
    listeners += inactive.map { |group_id| build_listener(group_id, false) }

    Karafka::Server.stubs(:listeners).returns(listeners)
  end

  def build_listener(group_id, active)
    stub(active?: active, subscription_group: build_subscription_group(group_id))
      .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
  end

  # These tests unit-test the listener's own readiness gate, not its reaction to the process
  # lifecycle. The full suite runs in random order and a prior test can leave `Karafka::App` in a
  # `done?` state (stopped/quieting/etc.); without pinning it here, that leaked state short-circuits
  # `#evaluate_healthy` to not-ready and fails every "should be ready" test under some seeds. The
  # draining tests below override this to `true` on purpose.
  before { Karafka::App.stubs(:done?).returns(false) }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end

  describe "#healthy? with a known active group set" do
    before { stub_listeners(active: %w[sg_a sg_b]) }

    it "is not ready before any group has polled" do
      assert_same false, listener.healthy?
    end

    it "is not ready when only some active groups have polled" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      assert_same false, listener.healthy?
    end

    it "is ready once every active group has polled" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      assert_same true, listener.healthy?
    end

    it "latches: an extra/unknown group tick after the gate opens keeps it ready" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_c"))
      assert_same true, listener.healthy?
    end

    it "ignores a fetch_loop event without a subscription group" do
      listener.on_connection_listener_fetch_loop(build_event(nil))
      assert_empty polled_groups
      assert_same false, listener.healthy?
    end
  end

  describe "#healthy? with inactive listeners" do
    before { stub_listeners(active: %w[sg_a sg_b], inactive: %w[sg_c sg_d]) }

    it "is not ready until every active one has polled" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      assert_same false, listener.healthy?
    end

    it "is ready without waiting for the inactive ones" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      assert_same true, listener.healthy?
    end

    it "does not expect the ones that became active after the set was resolved" do
      assert_same false, listener.healthy?

      stub_listeners(active: %w[sg_a sg_b sg_c], inactive: %w[sg_d])
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      assert_same true, listener.healthy?
    end
  end

  describe "#healthy? the all-groups-polled latch is monotonic" do
    before { stub_listeners(active: %w[sg_a]) }

    it "stays ready if the poll tracking set is later emptied" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      assert_same true, listener.healthy?

      # The latch only ever goes false -> true, so emptying the tracked set must not flip it back.
      polled_groups.clear
      assert_same true, listener.healthy?
    end
  end

  describe "#healthy? while the process is shutting down or quieting" do
    before { stub_listeners(active: %w[sg_a]) }

    # Each of these states makes Karafka::App.done? true.
    %i[quieting? quiet? stopping? stopped? terminated?].each do |state|
      context "when Karafka::App is #{state.to_s.delete("?")}" do
        before do
          listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
          Karafka::App.stubs(:done?).returns(true)
        end

        it "reports not-ready even though all groups polled (so k8s can drain it)" do
          assert_same false, listener.healthy?
        end
      end
    end

    it "becomes ready again only while not draining" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      assert_same true, listener.healthy?

      Karafka::App.stubs(:done?).returns(true)
      assert_same false, listener.healthy?
    end
  end

  describe "#healthy? fallback when the active set can't be determined" do
    context "when there are no listeners" do
      before { stub_listeners }

      it "falls back to 'at least one group polled' so a pod is never wedged un-ready" do
        assert_same false, listener.healthy?
        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
        assert_same true, listener.healthy?
      end
    end

    context "when all listeners are inactive" do
      before { stub_listeners(inactive: %w[sg_a sg_b]) }

      it "does not resolve the expected set until one becomes active" do
        assert_same false, listener.healthy?

        stub_listeners(active: %w[sg_a], inactive: %w[sg_b])
        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
        assert_same true, listener.healthy?
      end
    end

    context "when Server.listeners raises" do
      let(:logged_errors) { [] }

      before do
        Karafka::Server.stubs(:listeners).raises(StandardError)
        Karafka.logger.stubs(:error).with { |*args| logged_errors << args }
      end

      it "falls back to 'at least one group polled'" do
        assert_same false, listener.healthy?
        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
        assert_same true, listener.healthy?
      end

      it "logs the swallowed discovery error exactly once" do
        3.times { listener.healthy? }

        assert_equal 1, logged_errors.size
      end

      it "does not dispatch on the shared error.occurred bus (would perturb other listeners)" do
        occurred = []
        Karafka.monitor.subscribe("error.occurred") { |event| occurred << event.payload }

        listener.healthy?

        assert_empty occurred
      end
    end

    context "when the expected set only becomes known after a fallback poll" do
      it "does not latch on the fallback: the authoritative gate applies once listeners are set" do
        # Listeners not assigned yet: fallback reports ready after one poll.
        stub_listeners
        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
        assert_same true, listener.healthy?

        # The assigned listeners reveal a second, not-yet-polled group. Because the fallback
        # never latched, readiness must drop back to not-ready until sg_b also polls.
        stub_listeners(active: %w[sg_a sg_b])
        assert_same false, listener.healthy?

        listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
        assert_same true, listener.healthy?
      end
    end
  end

  describe "#status_body" do
    before { stub_listeners(active: %w[sg_a sg_b]) }

    it "preserves the base envelope fields from BaseListener#status_body" do
      body = listener.send(:status_body)

      %i[status timestamp port process_id].each { |key| assert_includes body, key }
    end

    it "reports the readiness fields before any group has polled" do
      body = listener.send(:status_body)

      assert_equal(
        {
          ready: false,
          polled_subscription_groups: 0,
          expected_subscription_groups: 2
        },
        body.slice(:ready, :polled_subscription_groups, :expected_subscription_groups)
      )
    end

    it "reports the readiness fields once every group has polled" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      body = listener.send(:status_body)

      assert_equal(
        {
          ready: true,
          polled_subscription_groups: 2,
          expected_subscription_groups: 2
        },
        body.slice(:ready, :polled_subscription_groups, :expected_subscription_groups)
      )
    end

    it "reports the base status as unhealthy until ready and healthy once ready" do
      assert_equal "unhealthy", listener.send(:status_body)[:status]
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      assert_equal "healthy", listener.send(:status_body)[:status]
    end

    it "derives status and the ready field from a single snapshot (they always agree)" do
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_a"))
      listener.on_connection_listener_fetch_loop(fetch_loop_event("sg_b"))
      body = listener.send(:status_body)
      assert_same body[:status] == "healthy", body[:ready]
    end

    it "does not leak the per-request health snapshot after the call" do
      listener.send(:status_body)
      assert_nil listener.instance_variable_get(:@health_snapshot)
    end
  end

  describe "thread safety (no-deadlock smoke check)" do
    before { stub_listeners(active: %w[sg_a]) }

    it "does not deadlock or raise when polled and probed concurrently" do
      # Built here, so the threads below do not build the lazy listener or Mocha stubs
      current_listener = listener
      event = fetch_loop_event("sg_a")

      threads = [
        Thread.new { 500.times { current_listener.on_connection_listener_fetch_loop(event) } },
        Thread.new { 500.times { current_listener.healthy? } }
      ]
      threads.each(&:join)
      assert_same true, listener.healthy?
    end
  end
end
