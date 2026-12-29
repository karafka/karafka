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

  describe "#on_partitions_assign with partitions still tracked" do
    let(:tracker) { Karafka::Instrumentation::AssignmentsTracker.instance }
    let(:instrument_stubbed) { false }
    let(:topics) { %w[topic_name other_topic_name].map { |name| build(:routing_topic, name: name) } }
    let(:subscription_group) do
      build(:routing_subscription_group, topics: Karafka::Routing::Topics.new(topics))
    end
    let(:tpl) { list(topics.first.name => [3, 4]) }
    let(:held) { { topics.first.name => [2, 3], topics.last.name => [1, 5] } }
    let(:published) { [] }
    let(:events) { published.map(&:id) }

    def list(partitions)
      result = Rdkafka::Consumer::TopicPartitionList.new
      partitions.each { |topic_name, ids| result.add_topic(topic_name, ids) }
      result.freeze
    end

    before do
      monitor.subscribe(tracker)

      local_published = published

      %w[assign revoke revoked].each do |name|
        monitor.subscribe("rebalance.partitions_#{name}") { |event| local_published << event }
      end

      callback.on_partitions_assigned(list(held))
    end

    after { tracker.clear }

    context "when the group is eager" do
      before { callback.on_partitions_assign(tpl) }

      it "expect to publish the revocation of all of them before the assign" do
        assert_equal %w[rebalance.partitions_revoked rebalance.partitions_assign], events
        assert_equal list(held), published.first[:tpl]
        assert_predicate published.first[:tpl], :frozen?
        assert_same tpl, published.last[:tpl]
      end

      it "expect the revocation to have the same details as a regular one" do
        assert_equal(
          published.last.payload.except(:tpl),
          published.first.payload.except(:tpl)
        )
      end

      it { assert_equal({}, tracker.current) }
    end

    context "when internal handlers are present" do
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

      before do
        manager.clear

        [[topics.first.name, 2], [topics.first.name, 3], ["not_held", 2]].each do |topic, partition|
          buffer << build(:kafka_fetched_message, topic: topic, partition: partition, offset: 7)
        end

        callback.on_partitions_assign(tpl)
      end

      it "expect to report the whole previous assignment as revoked and drop its messages" do
        left = []
        buffer.each { |topic, partition, messages| left << [topic, partition] if messages.any? }

        assert_equal held, manager.revoked_partitions
        assert_equal [["not_held", 2]], left
      end
    end

    context "when nothing is assigned anymore" do
      let(:tpl) { list({}) }

      before { callback.on_partitions_assign(tpl) }

      it "expect to publish the revocation as well" do
        assert_equal %w[rebalance.partitions_revoked rebalance.partitions_assign], events
        assert_equal list(held), published.first[:tpl]
      end
    end

    context "when a regular revoke came first" do
      before do
        callback.on_partitions_revoked(list(held))
        published.clear
        callback.on_partitions_assign(tpl)
      end

      it { assert_equal %w[rebalance.partitions_assign], events }
    end

    context "when the client was reset in between" do
      before do
        tracker.on_client_reset(subscription_group: subscription_group)
        callback.on_partitions_assign(tpl)
      end

      it { assert_equal %w[rebalance.partitions_assign], events }
    end

    context "when only another subscription group holds partitions" do
      # The same topic name, as when many consumer groups consume one topic
      let(:other_subscription_group) do
        topic = build(:routing_topic, name: topics.first.name)
        build(:routing_subscription_group, topics: Karafka::Routing::Topics.new([topic]))
      end

      before do
        tracker.on_client_reset(subscription_group: subscription_group)
        described_class
          .new(other_subscription_group, client_id, [])
          .on_partitions_assigned(list(other_subscription_group.topics.first.name => [1, 2]))
        callback.on_partitions_assign(tpl)
      end

      it "expect not to publish any revocation and to leave its partitions tracked" do
        assert_equal %w[rebalance.partitions_assign], events
        assert_equal({ other_subscription_group.topics.first => [1, 2] }, tracker.current)
      end
    end

    context "when a revocation subscriber raises" do
      let(:tracked_errors) { [] }

      before do
        local_errors = tracked_errors

        monitor.subscribe("rebalance.partitions_revoked") { raise }
        monitor.subscribe("error.occurred") { |event| local_errors << event[:type] }

        callback.on_partitions_assign(tpl)
      end

      it "expect to report it and still publish the assign" do
        assert_equal %w[callbacks.rebalance.partitions_revoked.error], tracked_errors
        assert_equal "rebalance.partitions_assign", events.last
      end
    end

    {
      "cooperative-sticky" => { "partition.assignment.strategy": "cooperative-sticky" },
      "KIP-848" => { "group.protocol": "consumer" }
    }.each do |name, settings|
      context "when the group uses #{name}" do
        before do
          kafka = subscription_group.kafka.merge(settings)
          subscription_group.stubs(:kafka).returns(kafka)
          callback.on_partitions_assign(tpl)
        end

        it "expect not to publish any revocation" do
          assert_equal %w[rebalance.partitions_assign], events
          assert_equal({ topics.first => [2, 3], topics.last => [1, 5] }, tracker.current)
        end
      end
    end
  end

  describe "#on_partitions_assign after a revocation subscriber raised" do
    let(:tracker) { Karafka::Instrumentation::AssignmentsTracker.instance }
    let(:handlers) { Karafka::App.config.internal.connection.rebalance_handlers }
    let(:instrument_stubbed) { false }
    let(:topic) { subscription_group.topics.first }
    let(:revoked) { [] }

    def list(*partitions)
      Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(topic.name, partitions) }
    end

    before do
      tracker.clear

      monitor.subscribe("rebalance.partitions_revoked") do |event|
        revoked << event[:tpl]
        raise
      end

      callback.on_partitions_assigned(list(0, 1))
    end

    after { tracker.clear }

    it "expect not to publish the same revocation again" do
      assert_equal({ topic => [0, 1] }, tracker.current)

      callback.on_partitions_revoked(list(0, 1))
      callback.on_partitions_assign(list(0))

      assert_equal [list(0, 1)], revoked
      assert_empty tracker.current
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
