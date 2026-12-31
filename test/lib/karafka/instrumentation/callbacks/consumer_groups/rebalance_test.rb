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

    context "when the rebalance manager and the buffer cleaner are subscribed" do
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
        monitor.subscribe(manager)
        monitor.subscribe(buffer_cleaner)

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
          .new(other_subscription_group, client_id)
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

    context "when a user subscriber raises" do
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
        monitor.subscribe(manager)
        monitor.subscribe(buffer_cleaner)

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to notify the subscribers after it, report one error and continue" do
        callback.on_partitions_revoked(tpl)

        assert_equal({ "topic_name" => [1] }, manager.revoked_partitions)
        assert_equal 0, buffer.size
        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_revoked.error", tracked_errors.first[:type]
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

    context "when a user subscriber raises" do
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
        monitor.subscribe(manager)
        monitor.subscribe(buffer_cleaner)

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") { |event| local_errors << event }
      end

      it "expect to notify the subscribers after it, report one error and continue" do
        callback.on_partitions_assigned(tpl)

        assert_equal({ "topic_name" => [1] }, manager.assigned_partitions)
        assert_equal 0, buffer.size
        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.rebalance.partitions_assigned.error", tracked_errors.first[:type]
      end
    end
  end
end
