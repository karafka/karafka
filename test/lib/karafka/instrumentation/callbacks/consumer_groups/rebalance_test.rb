# frozen_string_literal: true

describe_current do
  let(:callback) { described_class.new(subscription_group, client_id) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:consumer_group_id) { consumer_group.id }
  let(:client_id) { rand.to_s }
  let(:consumer_group) { subscription_group.group }
  let(:tpl) { rand }
  let(:monitor) { Karafka::Instrumentation::Monitor.new }
  let(:previous_monitor) { Karafka::App.config.monitor }
  let(:instrumented) { [] }
  let(:instrument_stubbed) { true }

  before do
    previous_monitor
    monitor.stubs(:instrument).with { |*args| instrumented << args } if instrument_stubbed
    Karafka::App.config.monitor = monitor
  end

  after { Karafka::App.config.monitor = previous_monitor }

  describe "#on_partitions_revoke" do
    before { callback.on_partitions_revoke(tpl) }

    it "expect to publish appropriate event" do
      assert_includes(
        instrumented,
        [
          "rebalance.partitions_revoke",
          {
            caller: callback,
            subscription_group_id: subscription_group_id,
            subscription_group: subscription_group,
            consumer_group_id: consumer_group_id,
            consumer_group: consumer_group,
            group_id: consumer_group_id,
            group: consumer_group,
            tpl: tpl,
            client_id: client_id
          }
        ]
      )
    end

    context "when handler contains error" do
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("rebalance.partitions_revoke") do
          raise
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        callback.on_partitions_revoke(tpl)

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_revoke.error", tracked_errors.first[:type]
      end
    end
  end

  describe "#on_partitions_assign" do
    before { callback.on_partitions_assign(tpl) }

    it "expect to publish appropriate event" do
      assert_includes(
        instrumented,
        [
          "rebalance.partitions_assign",
          {
            caller: callback,
            subscription_group_id: subscription_group_id,
            subscription_group: subscription_group,
            consumer_group_id: consumer_group_id,
            consumer_group: consumer_group,
            group_id: consumer_group_id,
            group: consumer_group,
            tpl: tpl,
            client_id: client_id
          }
        ]
      )
    end
  end

  describe "#on_partitions_revoked" do
    before { callback.on_partitions_revoked(tpl) }

    it "expect to publish appropriate event" do
      assert_includes(
        instrumented,
        [
          "rebalance.partitions_revoked",
          {
            caller: callback,
            subscription_group_id: subscription_group_id,
            subscription_group: subscription_group,
            consumer_group_id: consumer_group_id,
            consumer_group: consumer_group,
            group_id: consumer_group_id,
            group: consumer_group,
            tpl: tpl,
            client_id: client_id
          }
        ]
      )
    end
  end

  describe "#on_partitions_assigned" do
    before { callback.on_partitions_assigned(tpl) }

    it "expect to publish appropriate event" do
      assert_includes(
        instrumented,
        [
          "rebalance.partitions_assigned",
          {
            caller: callback,
            subscription_group_id: subscription_group_id,
            subscription_group: subscription_group,
            consumer_group_id: consumer_group_id,
            consumer_group: consumer_group,
            group_id: consumer_group_id,
            group: consumer_group,
            tpl: tpl,
            client_id: client_id
          }
        ]
      )
    end
  end
end
