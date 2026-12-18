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
    let(:executor2) { described_class.new(group_id, client, topic) }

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
      consumer.stubs(:on_consume).with { calls << :old }
    end

    it "expect to run consumer" do
      executor.consume

      assert_equal [:old], calls
    end

    context "when consumer persistence is on and the consumer class changed" do
      before do
        topic.stubs(:consumer_persistence).returns(true)
        executor.before_schedule_consume(messages)
        topic.stubs(:consumer_class).returns(Class.new)

        executor.consume
      end

      it "expect to run consume on the same consumer instance" do
        assert_equal [:old], calls
      end
    end

    context "when consumer persistence is off and the consumer class did not change" do
      before do
        topic.stubs(:consumer_persistence).returns(false)
        topic.stubs(:consumer_class).returns(consumer.class)
        consumer.stubs(:on_reloaded).with { calls << :reloaded }

        executor.consume
      end

      it "expect to run consume on the same consumer instance" do
        assert_equal [:old], calls
      end
    end

    context "when consumer persistence is off and the consumer class changed" do
      let(:reloaded_class) do
        ClassBuilder.inherit(Karafka::BaseConsumer) do
          def consume
          end
        end
      end

      let(:reloaded) { reloaded_class.new }

      before do
        # Build the instance before stubbing `#new`, so the stub does not intercept its creation
        reloaded_instance = reloaded
        topic.stubs(:consumer_persistence).returns(false)
        executor.before_schedule_consume(messages)
        topic.stubs(:consumer_class).returns(reloaded_class)
        reloaded_class.stubs(:new).returns(reloaded_instance)
        reloaded_instance.stubs(:on_consume).with { calls << :new }

        executor.consume
      end

      it "expect to run consume on the rebuilt consumer" do
        assert_equal [:new], calls
      end

      it "expect to move the messages batch to the rebuilt consumer" do
        assert_same consumer.messages, reloaded.messages
      end

      it "expect to assign the same client and coordinator to the rebuilt consumer" do
        assert_same client, reloaded.client
        assert_same coordinator, reloaded.coordinator
      end

      it "expect the rebuilt consumer to include the same strategy and expansions" do
        # Mocha prepends its own module to the stubbed instances' singleton classes, so only
        # the named modules are compared
        included = lambda do |instance, klass|
          (instance.singleton_class.ancestors - klass.ancestors).select do |mod|
            mod.name.to_s.start_with?("Karafka::")
          end
        end

        rebuilt = included.call(reloaded, reloaded_class)

        refute_empty rebuilt
        assert_equal included.call(consumer, consumer.class), rebuilt
      end
    end

    context "when consumer persistence is off and the consumer class fails to load" do
      let(:error) { SyntaxError.new("broken consumer file") }
      let(:occurrences) do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |occurred| errors << occurred }
        errors
      end

      before do
        topic.stubs(:consumer_persistence).returns(false)
        executor.before_schedule_consume(messages)
        coordinator.start(messages)
        # The listener increments this when scheduling the consume job
        coordinator.increment(:consume)
        topic.stubs(:consumer_class).raises(error)
        occurrences

        executor.consume
      end

      it "expect to keep the previous consumer instance and not run consume" do
        assert_equal [], calls
      end

      it "expect to record the failure on the coordinator so the batch is retried" do
        assert coordinator.failure?
        refute coordinator.success?
      end

      it "expect to decrement the consume jobs count so it does not leak" do
        # The failed job already decremented, so one more decrement must hit the guard for a
        # count that went below zero
        assert_raises(Karafka::Errors::InvalidCoordinatorStateError) do
          coordinator.decrement(:consume)
        end
      end

      it "expect to notify about the failure as a consumer consume error" do
        assert_equal 1, occurrences.size
        assert_equal "consumer.consume.error", occurrences.first[:type]
        assert_same error, occurrences.first[:error]
        assert_same consumer, occurrences.first[:caller]
      end
    end

    context "when consumer persistence is off and the state handover to the rebuilt consumer fails" do
      let(:error) { RuntimeError.new("failed state handover") }
      let(:reloaded_class) do
        ClassBuilder.inherit(Karafka::BaseConsumer) do
          def consume
          end
        end
      end

      let(:reloaded) { reloaded_class.new }

      before do
        # Build the instance before stubbing `#new`, so the stub does not intercept its creation
        reloaded_instance = reloaded
        topic.stubs(:consumer_persistence).returns(false)
        executor.before_schedule_consume(messages)
        coordinator.start(messages)
        # The listener increments this when scheduling the consume job
        coordinator.increment(:consume)
        topic.stubs(:consumer_class).returns(reloaded_class)
        reloaded_class.stubs(:new).returns(reloaded_instance)
        reloaded_instance.stubs(:on_reloaded).raises(error)

        executor.consume
      end

      it "expect to keep the previous consumer instance and not run consume" do
        assert_equal [], calls
      end

      it "expect the next consume to attempt the rebuild again and not run on the half-built instance" do
        reloaded.stubs(:on_consume).with { calls << :new }
        # The retry is a new job, so the listener increments the count again
        coordinator.increment(:consume)

        executor.consume

        # The class is still broken, so the rebuild is attempted and contained again
        assert_equal [], calls
      end

      it "expect the next consume to run on the kept previous instance once the class resolves to it" do
        topic.stubs(:consumer_class).returns(consumer.class)
        # The retry is a new job, so the listener increments the count again
        coordinator.increment(:consume)

        executor.consume

        assert_equal [:old], calls
      end

      it "expect to record the failure on the coordinator so the batch is retried" do
        assert coordinator.failure?
        refute coordinator.success?
      end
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
