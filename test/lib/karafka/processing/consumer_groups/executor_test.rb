# frozen_string_literal: true

describe_current do
  let(:executor) { described_class.new(group_id, client, coordinator) }
  let(:group_id) { rand.to_s }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:coordinator) { build(:processing_coordinator) }
  let(:topic) { coordinator.topic }
  let(:messages) { [build(:messages_message)] }
  let(:calls) { [] }
  let(:consumer) do
    ClassBuilder.inherit(topic.consumer) do
      def consume
      end
    end.new
  end

  before do
    # The consumer class inherits from the stubbed one, so it has to be built first
    built_consumer = consumer
    topic.consumer.stubs(:new).returns(built_consumer)
  end

  describe "#id" do
    let(:executor2) { described_class.new(group_id, client, coordinator) }

    it { assert_kind_of String, executor.id }

    it "expect not to be the same between executors" do
      refute_equal executor2.id, executor.id
    end
  end

  describe "#group_id" do
    it { assert_equal group_id, executor.group_id }
  end

  describe "#before_schedule_consume" do
    before { consumer.stubs(:on_before_schedule_consume).with { |*args| calls << args } }

    it do
      executor.before_schedule_consume(messages)
    end

    it "expect to build appropriate messages batch" do
      executor.before_schedule_consume(messages)

      assert_equal messages.first.raw_payload, consumer.messages.first.raw_payload
    end

    it "expect to assign appropriate coordinator" do
      executor.before_schedule_consume(messages)

      assert_equal coordinator, consumer.coordinator
    end

    it "expect to build metadata with proper details" do
      executor.before_schedule_consume(messages)

      assert_equal topic.name, consumer.messages.metadata.topic
    end

    it "expect to run consumer on_before_schedule_consume" do
      executor.before_schedule_consume(messages)

      assert_equal [[]], calls
    end

    context "when parallel deserialization is off" do
      it "expect not to dispatch to the pool" do
        executor.before_schedule_consume(messages)

        assert_nil consumer.messages.metadata.deserialization
      end
    end

    context "when parallel deserialization is on" do
      let(:pool) { Karafka::Deserializing::Parallel::Pool.instance }
      let(:immediate) { Karafka::Deserializing::Parallel::Immediate.instance }

      before do
        topic.deserializing.stubs(:parallel?).returns(true)
        pool.stubs(:dispatch_async).returns(immediate)
      end

      it "expect to dispatch to the pool and store the result" do
        executor.before_schedule_consume(messages)

        assert_equal immediate, consumer.messages.metadata.deserialization
      end

      context "when a message is already deserialized" do
        before { messages.first.payload = {} }

        it "expect not to dispatch to the pool" do
          pool.expects(:dispatch_async).never

          executor.before_schedule_consume(messages)
        end
      end
    end
  end

  describe "#before_consume" do
    before do
      consumer.stubs(:on_before_consume).with { |*args| calls << args }
      executor.before_consume
    end

    it "expect to run consumer#on_before_consume" do
      assert_equal [[]], calls
    end
  end

  describe "#consume" do
    before do
      consumer.stubs(:on_consume).with { |*args| calls << args }
      executor.consume
    end

    it "expect to run consumer" do
      assert_equal 1, calls.size
    end
  end

  describe "#before_schedule_eofed" do
    before { consumer.stubs(:on_before_schedule_eofed).with { |*args| calls << args } }

    context "when consumer is defined as it was in use" do
      before { executor.send(:consumer) }

      it do
        executor.before_schedule_eofed
      end

      it "expect to run consumer on_before_schedule" do
        executor.before_schedule_eofed

        assert_equal [[]], calls
      end
    end

    context "when consumer is not defined as it was not in use" do
      it do
        executor.before_schedule_eofed
      end

      it "expect to run consumer on_before_schedule" do
        executor.before_schedule_eofed

        assert_equal [[]], calls
      end
    end
  end

  describe "#eofed" do
    before { consumer.stubs(:on_eofed).with { |*args| calls << args } }

    context "when the consumer was not yet used" do
      before { executor.eofed }

      it "expect to run consumer as it reached eof without any data" do
        assert_equal 1, calls.size
      end
    end

    context "when the consumer was in use and exists" do
      before do
        consumer.stubs(:on_consume)
        executor.consume
        executor.eofed
      end

      it "expect to run consumer" do
        assert_equal [[]], calls
      end
    end
  end

  describe "#before_schedule_revoked" do
    before { consumer.stubs(:on_before_schedule_revoked).with { |*args| calls << args } }

    context "when consumer is defined as it was in use" do
      before { executor.send(:consumer) }

      it do
        executor.before_schedule_revoked
      end

      it "expect to run consumer on_before_schedule" do
        executor.before_schedule_revoked

        assert_equal [[]], calls
      end
    end

    context "when consumer is not defined as it was not in use" do
      it do
        executor.before_schedule_revoked
      end

      it "expect not to run consumer on_before_schedule" do
        executor.before_schedule_revoked

        assert_empty calls
      end
    end
  end

  describe "#revoked" do
    before { consumer.stubs(:on_revoked).with { |*args| calls << args } }

    context "when the consumer was not yet used" do
      before { executor.revoked }

      it "expect not to run consumer as it never received any messages" do
        assert_empty calls
      end
    end

    context "when the consumer was in use and exists" do
      before do
        consumer.stubs(:on_consume)
        executor.consume
        executor.revoked
      end

      it "expect to run consumer" do
        assert_equal [[]], calls
      end
    end
  end

  describe "#after_consume" do
    before do
      consumer.stubs(:on_consume)
      consumer.stubs(:on_after_consume).with { |*args| calls << args }
      executor.consume
      executor.after_consume
    end

    it "expect to run consumer" do
      assert_equal [[]], calls
    end
  end

  describe "#before_schedule_idle" do
    before { consumer.stubs(:on_before_schedule_idle).with { |*args| calls << args } }

    it do
      executor.before_schedule_idle
    end

    it "expect to run consumer on_before_schedule" do
      executor.before_schedule_idle

      assert_equal [[]], calls
    end
  end

  describe "#idle" do
    before do
      consumer.stubs(:on_idle).with { |*args| calls << args }
      executor.idle
    end

    it "expect to run consumer on_idle" do
      assert_equal [[]], calls
    end
  end

  describe "#before_schedule_shutdown" do
    before { consumer.stubs(:on_before_schedule_shutdown).with { |*args| calls << args } }

    context "when consumer is defined as it was in use" do
      before { executor.send(:consumer) }

      it do
        executor.before_schedule_shutdown
      end

      it "expect to run consumer on_before_schedule" do
        executor.before_schedule_shutdown

        assert_equal [[]], calls
      end
    end

    context "when consumer is not defined as it was not in use" do
      it do
        executor.before_schedule_shutdown
      end

      it "expect not to run consumer on_before_schedule" do
        executor.before_schedule_shutdown

        assert_empty calls
      end
    end
  end

  describe "#shutdown" do
    before { consumer.stubs(:on_shutdown).with { |*args| calls << args } }

    context "when the consumer was not yet used" do
      before { executor.shutdown }

      it "expect not to run consumer as it never received any messages" do
        assert_empty calls
      end
    end

    context "when the consumer was in use and exists" do
      before do
        consumer.stubs(:on_consume)
        executor.consume
        executor.shutdown
      end

      it "expect to run consumer" do
        assert_equal [[]], calls
      end
    end
  end
end
