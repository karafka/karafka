# frozen_string_literal: true

describe_current do
  let(:callback) { described_class.new(subscription_group, client_id, handlers) }

  let(:handlers) { [] }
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
  let(:tracked_errors) { [] }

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

    context "when internal handlers are present" do
      let(:handlers) { [manager] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end

      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      it "expect not to run the handlers on a pre-revoke event" do
        refute manager.changed?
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

    context "when handler contains error" do
      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("rebalance.partitions_assign") do
          raise
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        callback.on_partitions_assign(tpl)

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_assign.error", tracked_errors.first[:type]
      end
    end

    context "when internal handlers are present" do
      let(:handlers) { [manager] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end

      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      it "expect not to run the handlers on a pre-assign event" do
        refute manager.changed?
      end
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

    context "when an internal handler is present" do
      let(:received) { [] }
      let(:handlers) { [handler] }
      let(:handler) do
        stub.responds_like_instance_of(
          Karafka::Connection::ConsumerGroups::Rebalancing::Manager
        ).tap do |handler|
          handler.stubs(:on_rebalance_partitions_revoked).with { |event| received << event }
        end
      end

      it "expect to pass it the monitoring event" do
        assert_equal 1, received.size
        assert_instance_of Karafka::Core::Monitoring::Event, received.first
        assert_equal "rebalance.partitions_revoked", received.first.id
        assert_equal subscription_group_id, received.first[:subscription_group_id]
        assert_equal tpl, received.first[:tpl]
      end
    end

    context "when a user subscriber raises" do
      let(:handlers) { [manager, buffer_cleaner] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:buffer_cleaner) do
        Karafka::Connection::ConsumerGroups::Rebalancing::BufferCleaner.new(
          subscription_group,
          buffer
        )
      end
      let(:buffer) { Karafka::Connection::RawMessagesBuffer.new }
      let(:instrument_stubbed) { false }
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        buffer << build(:kafka_fetched_message, topic: "topic_name", partition: 1, offset: 5)

        monitor.subscribe("rebalance.partitions_revoked") { raise }

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to run the handlers, report one error and continue" do
        callback.on_partitions_revoked(tpl)

        assert_equal({ "topic_name" => [1] }, manager.revoked_partitions)
        assert_equal 0, buffer.size
        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_revoked.error", tracked_errors.first[:type]
      end
    end

    context "when a user subscriber does not raise" do
      let(:handlers) { [manager] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:instrument_stubbed) { false }
      let(:seen) { [] }
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        monitor.subscribe("rebalance.partitions_revoked") { seen << manager.revoked_partitions }
      end

      it "expect the subscriber to already see the tracked partitions" do
        callback.on_partitions_revoked(tpl)

        assert_equal [{ "topic_name" => [1] }], seen
        assert_empty tracked_errors
      end
    end

    context "when a handler raises" do
      let(:handlers) { [raising_handler, manager] }
      let(:instrument_stubbed) { false }
      let(:seen) { [] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:raising_handler) do
        Class.new do
          def on_rebalance_partitions_revoked(_event)
            raise
          end
        end.new
      end
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        local_errors = tracked_errors

        monitor.subscribe("rebalance.partitions_revoked") { seen << true }
        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to report it once, run the next handler and publish the event" do
        callback.on_partitions_revoked(tpl)

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_revoked.error", tracked_errors.first[:type]
        assert_equal({ "topic_name" => [1] }, manager.revoked_partitions)
        assert_equal [true], seen
      end
    end

    context "when a handler does not respond to the event" do
      let(:handlers) { [Object.new] }
      let(:instrument_stubbed) { false }

      before do
        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to skip it without an error" do
        callback.on_partitions_revoked(tpl)

        assert_empty tracked_errors
      end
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

    context "when an internal handler is present" do
      let(:received) { [] }
      let(:handlers) { [handler] }
      let(:handler) do
        stub.responds_like_instance_of(
          Karafka::Connection::ConsumerGroups::Rebalancing::Manager
        ).tap do |handler|
          handler.stubs(:on_rebalance_partitions_assigned).with { |event| received << event }
        end
      end

      it "expect to pass it the monitoring event" do
        assert_equal 1, received.size
        assert_instance_of Karafka::Core::Monitoring::Event, received.first
        assert_equal "rebalance.partitions_assigned", received.first.id
        assert_equal subscription_group_id, received.first[:subscription_group_id]
        assert_equal tpl, received.first[:tpl]
      end
    end

    context "when a user subscriber raises" do
      let(:handlers) { [manager, buffer_cleaner] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:buffer_cleaner) do
        Karafka::Connection::ConsumerGroups::Rebalancing::BufferCleaner.new(
          subscription_group,
          buffer
        )
      end
      let(:buffer) { Karafka::Connection::RawMessagesBuffer.new }
      let(:instrument_stubbed) { false }
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        buffer << build(:kafka_fetched_message, topic: "topic_name", partition: 1, offset: 5)

        monitor.subscribe("rebalance.partitions_assigned") { raise }

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to run the handlers, report one error and continue" do
        callback.on_partitions_assigned(tpl)

        assert_equal({ "topic_name" => [1] }, manager.assigned_partitions)
        assert_equal 0, buffer.size
        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_assigned.error", tracked_errors.first[:type]
      end
    end

    context "when a user subscriber does not raise" do
      let(:handlers) { [manager] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:instrument_stubbed) { false }
      let(:seen) { [] }
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        monitor.subscribe("rebalance.partitions_assigned") { seen << manager.assigned_partitions }
      end

      it "expect the subscriber to already see the tracked partitions" do
        callback.on_partitions_assigned(tpl)

        assert_equal [{ "topic_name" => [1] }], seen
        assert_empty tracked_errors
      end
    end

    context "when a handler raises" do
      let(:handlers) { [raising_handler, manager] }
      let(:instrument_stubbed) { false }
      let(:seen) { [] }
      let(:manager) do
        Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group_id)
      end
      let(:raising_handler) do
        Class.new do
          def on_rebalance_partitions_assigned(_event)
            raise
          end
        end.new
      end
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
      end

      before do
        local_errors = tracked_errors

        monitor.subscribe("rebalance.partitions_assigned") { seen << true }
        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to report it once, run the next handler and publish the event" do
        callback.on_partitions_assigned(tpl)

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_assigned.error", tracked_errors.first[:type]
        assert_equal({ "topic_name" => [1] }, manager.assigned_partitions)
        assert_equal [true], seen
      end
    end

    context "when a handler does not respond to the event" do
      let(:handlers) { [Object.new] }
      let(:instrument_stubbed) { false }

      before do
        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to skip it without an error" do
        callback.on_partitions_assigned(tpl)

        assert_empty tracked_errors
      end
    end
  end

  describe "raising error.occurred subscriber" do
    let(:instrument_stubbed) { false }
    let(:logger) { Karafka::App.config.logger }
    let(:logged) { [] }

    before do
      %w[revoke assign revoked assigned].each do |name|
        monitor.subscribe("rebalance.partitions_#{name}") { raise "event error" }
      end

      monitor.subscribe("error.occurred") { raise "reporting error" }
    end

    %w[revoke assign revoked assigned].each do |name|
      context "when it happens on partitions_#{name}" do
        before { logger.stubs(:error).with { |message| logged << message } }

        it "expect to log both errors and not to raise" do
          callback.public_send("on_partitions_#{name}", tpl)

          assert_equal 1, logged.size
          assert_includes logged.first, "callbacks.rebalance.partitions_#{name}.error"
          assert_includes logged.first, "RuntimeError: event error"
          assert_includes logged.first, "RuntimeError: reporting error"
        end
      end
    end

    context "when the logger raises as well" do
      before { logger.stubs(:error).raises(IOError) }

      it "expect not to raise" do
        callback.on_partitions_revoke(tpl)
      end
    end
  end
end
