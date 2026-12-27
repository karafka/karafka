# frozen_string_literal: true

describe_current do
  let(:callback) { described_class.new(subscription_group, client_id) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:consumer_group_id) { subscription_group.group.id }
  let(:client_id) { rand.to_s }
  let(:tpl) { rand }
  let(:monitor) { Karafka::Instrumentation::Monitor.new }
  let(:previous_monitor) { Karafka::App.config.monitor }
  let(:tracked_errors) { [] }

  before do
    previous_monitor
    Karafka::App.config.monitor = monitor

    local_errors = tracked_errors

    monitor.subscribe("error.occurred") do |event|
      local_errors << event
    end
  end

  after { Karafka::App.config.monitor = previous_monitor }

  describe "#on_offsets_commit_failed" do
    context "when the commit failed" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before { callback.on_offsets_commit_failed(error, tpl) }

      it "expect to publish the error with the commit details" do
        assert_equal 1, tracked_errors.size
        assert_equal(
          {
            caller: callback,
            subscription_group_id: subscription_group.id,
            consumer_group_id: consumer_group_id,
            group_id: consumer_group_id,
            client_id: client_id,
            type: "connection.client.commit_offsets.error",
            error: error,
            tpl: tpl
          },
          tracked_errors.first.payload
        )
      end
    end

    Karafka::Connection::Proxy::COMMIT_HANDLED_ERRORS.each do |code|
      context "when the commit failed with #{code} that the proxy handles without raising" do
        let(:error) { stub(code: code).responds_like_instance_of(Rdkafka::RdkafkaError) }

        before { callback.on_offsets_commit_failed(error, tpl) }

        it { assert_empty tracked_errors }
      end
    end

    context "when an error.occurred subscriber fails on the commit error" do
      before do
        monitor.subscribe("error.occurred") do |event|
          raise StandardError if event[:type] == "connection.client.commit_offsets.error"
        end
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        error = Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL)

        callback.on_offsets_commit_failed(error, tpl)

        assert_equal "callbacks.offset_commit.error", tracked_errors.last[:type]
      end
    end
  end

  describe "#offsets_commit_succeeded_listened?" do
    context "when nothing subscribes to client.offsets.committed" do
      it { assert_same false, callback.offsets_commit_succeeded_listened? }
    end

    context "when something subscribes to client.offsets.committed" do
      before { monitor.subscribe("client.offsets.committed") { nil } }

      it { assert_same true, callback.offsets_commit_succeeded_listened? }
    end

    context "when the monitor cannot list its listeners" do
      before { monitor.stubs(:listeners).raises(StandardError) }

      it "expect to report it and skip the successful commits" do
        assert_same false, callback.offsets_commit_succeeded_listened?
        assert_equal "callbacks.offset_commit.error", tracked_errors.last[:type]
      end
    end
  end

  describe "#on_offsets_commit_succeeded" do
    let(:committed) { [] }

    before do
      local_committed = committed

      monitor.subscribe("client.offsets.committed") do |event|
        local_committed << event
      end
    end

    context "when the commit succeeded" do
      before { callback.on_offsets_commit_succeeded(tpl) }

      it "expect to publish the commit details" do
        assert_equal 1, committed.size
        assert_equal(
          {
            caller: callback,
            subscription_group_id: subscription_group.id,
            subscription_group: subscription_group,
            consumer_group_id: consumer_group_id,
            consumer_group: subscription_group.group,
            group_id: consumer_group_id,
            group: subscription_group.group,
            client_id: client_id,
            tpl: tpl
          },
          committed.first.payload
        )
      end

      it { assert_empty tracked_errors }
    end

    context "when a client.offsets.committed subscriber fails" do
      before do
        monitor.subscribe("client.offsets.committed") do
          raise StandardError
        end
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        callback.on_offsets_commit_succeeded(tpl)

        assert_equal "callbacks.offset_commit.error", tracked_errors.last[:type]
      end
    end
  end
end
