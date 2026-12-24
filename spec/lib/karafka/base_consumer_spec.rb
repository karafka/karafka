# frozen_string_literal: true

RSpec.describe_current do
  subject(:consumer) do
    instance = working_class.new
    instance.coordinator = coordinator
    instance.singleton_class.include Karafka::Processing::ConsumerGroups::Strategies::Default
    instance
  end

  it "expect Karafka::BaseConsumer to alias Karafka::Consumers::ConsumerGroup" do
    expect(described_class).to equal(Karafka::Consumers::ConsumerGroup)
  end

  %i[pause resume seek revoked? retrying? attempt retry_after_pause].each do |method_name|
    it "expect ##{method_name} to be private" do
      expect(described_class.private_method_defined?(method_name)).to be(true)
      expect(consumer.respond_to?(method_name)).to be(false)
    end
  end

  it "expect to be a consumer-group consumer" do
    expect(consumer.group_type).to eq(:consumer)
    expect(consumer).to be_consumer_group
    expect(consumer).not_to be_share_group
  end

  let(:coordinator) { build(:processing_coordinator, seek_offset: -1) }
  let(:topic) { coordinator.topic }
  let(:client) { instance_double(Karafka::Connection::ConsumerGroups::Client, pause: true) }
  let(:first_message) { instance_double(Karafka::Messages::Message, offset: offset, partition: 0) }
  let(:last_message) { instance_double(Karafka::Messages::Message, offset: offset, partition: 0) }
  let(:offset) { 123 }

  let(:messages) do
    instance_double(
      Karafka::Messages::Messages,
      first: first_message,
      last: last_message,
      metadata: Karafka::Messages::BatchMetadata.new(
        topic: topic.name,
        partition: 0,
        processed_at: Time.now
      )
    )
  end

  let(:working_class) do
    ClassBuilder.inherit(described_class) do
      attr_reader :consumed

      def consume
        self
      end
    end
  end

  before { allow(client).to receive(:assignment_lost?).and_return(false) }

  it { expect(consumer.send(:used?)).to be(false) }

  describe "#consume" do
    let(:working_class) { ClassBuilder.inherit(described_class) }

    it { expect { consumer.send(:consume) }.to raise_error NotImplementedError }
  end

  describe "ownership result contracts" do
    let(:marking_message) { instance_double(Karafka::Messages::Message, offset: 200) }

    before do
      coordinator.seek_offset = 100
      consumer.coordinator = coordinator
      consumer.client = client
      consumer.messages = messages
    end

    %i[mark_as_consumed mark_as_consumed!].each do |method|
      describe "##{method}" do
        context "when the client marking fails due to ownership loss" do
          before do
            allow(client).to receive(method).and_return(false)
            allow(client).to receive(:assignment_lost?).and_return(true)
          end

          it "expect false (never the revocation status) and a revoked coordinator" do
            expect(consumer.public_send(method, marking_message)).to be(false)
            expect(coordinator.revoked?).to be(true)
          end

          it "expect not to advance the seek offset" do
            consumer.public_send(method, marking_message)

            expect(consumer.seek_offset).to eq(100)
          end
        end

        context "when the client marking succeeds" do
          before { allow(client).to receive(method).and_return(true) }

          it "expect true and an advanced seek offset" do
            expect(consumer.public_send(method, marking_message)).to be(true)
            expect(consumer.seek_offset).to eq(201)
          end
        end
      end
    end

    describe "#commit_offsets!" do
      context "when the client commit fails due to ownership loss" do
        before do
          allow(client).to receive_messages(commit_offsets: false, assignment_lost?: true)
        end

        it "expect false (never the revocation status) and a revoked coordinator" do
          expect(consumer.commit_offsets!).to be(false)
          expect(coordinator.revoked?).to be(true)
        end
      end

      context "when the client commit fails but the partition was retained" do
        before do
          allow(client).to receive_messages(commit_offsets: false, assignment_lost?: false)
        end

        it "expect false - a failed commit must never report fencing success" do
          expect(consumer.commit_offsets!).to be(false)
        end
      end

      context "when the client commit succeeds" do
        before { allow(client).to receive(:commit_offsets).and_return(true) }

        it { expect(consumer.commit_offsets!).to be(true) }
      end

      context "when the client checks the partition ownership" do
        before do
          allow(client).to receive(:commit_offsets).with(async: false).and_yield
          allow(client).to receive(:cooperatively_assigned?).and_return(true)

          consumer.commit_offsets!
        end

        it "expect to check the partition of this consumer" do
          expect(client)
            .to have_received(:cooperatively_assigned?)
            .with(coordinator.topic.name, coordinator.partition)
        end
      end

      context "when the partition was already revoked" do
        before do
          coordinator.revoke
          allow(client).to receive(:commit_offsets)
        end

        it "expect false without a commit attempt" do
          expect(consumer.commit_offsets!).to be(false)
          expect(client).not_to have_received(:commit_offsets)
        end
      end
    end
  end

  describe "#critical_error?" do
    it { expect(consumer.send(:critical_error?, nil)).to be(false) }
    it { expect(consumer.send(:critical_error?, StandardError.new)).to be(false) }
    it { expect(consumer.send(:critical_error?, SystemExit.new)).to be(true) }
    it { expect(consumer.send(:critical_error?, NoMemoryError.new)).to be(true) }

    context "when a user-defined class is configured as critical" do
      let(:custom_error) { Class.new(StandardError) }

      before { allow(consumer).to receive(:critical_errors).and_return([custom_error]) }

      it { expect(consumer.send(:critical_error?, custom_error.new)).to be(true) }
      it { expect(consumer.send(:critical_error?, SystemExit.new)).to be(false) }
    end
  end

  describe "#messages" do
    before { consumer.messages = messages }

    it { expect(consumer.messages).to eq messages }
  end

  describe "#client" do
    before { consumer.client = client }

    it "expect to return current persisted client" do
      expect(consumer.client).to eq client
    end
  end

  describe "#on_consume and #on_after_consume" do
    let(:consume_with_after) do
      lambda do
        consumer.on_before_consume
        consumer.on_consume
        consumer.on_after_consume
      end
    end

    before do
      coordinator.seek_offset = messages.first.offset
      consumer.coordinator = coordinator
      consumer.client = client
      consumer.messages = messages
      allow(coordinator.pause_tracker).to receive(:pause)
    end

    context "when everything went ok on consume with manual offset management" do
      before do
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom)
        topic.manual_offset_management true
      end

      it { expect { consume_with_after.call }.not_to raise_error }

      it "expect to run proper instrumentation" do
        Karafka.monitor.subscribe("consumer.consumed") do |event|
          expect(event.payload[:caller]).to eq(consumer)
        end

        consume_with_after.call
      end

      it "expect to never run consumption marking" do
        allow(consumer).to receive(:mark_as_consumed)
        consume_with_after.call
        expect(consumer).not_to have_received(:mark_as_consumed)
      end
    end

    context "when there was an error on consume with manual offset management" do
      before { consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom) }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def consume
            raise StandardError
          end
        end
      end

      it { expect { consume_with_after.call }.not_to raise_error }

      it "expect to pause based on the first message ever received" do
        consume_with_after.call

        expect(client)
          .to have_received(:pause)
          .with(topic.name, first_message.partition, offset, 500)
      end

      it "expect to pause with time tracker" do
        consume_with_after.call
        expect(coordinator.pause_tracker).to have_received(:pause)
      end

      it "expect to track this with an instrumentation" do
        Karafka.monitor.subscribe("error.occurred") do |event|
          expect(event.payload[:caller]).to eq(consumer)
          expect(event.payload[:error]).to eq(StandardError)
          expect(event.payload[:type]).to eq("consumer.consume.error")
        end
      end
    end

    context "when there was a non-StandardError on consume" do
      before { consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom) }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def consume
            # Descends from ScriptError, not StandardError
            raise NotImplementedError
          end
        end
      end

      it { expect { consume_with_after.call }.not_to raise_error }

      it "expect to record the failure and engage the retry pause" do
        consume_with_after.call

        expect(client)
          .to have_received(:pause)
          .with(topic.name, first_message.partition, offset, 500)
      end

      it "expect to track this with an instrumentation" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

        consume_with_after.call

        expect(errors.last.payload[:error]).to be_a(NotImplementedError)
        expect(errors.last.payload[:type]).to eq("consumer.consume.error")
      end
    end

    context "when there was a process-critical error on consume" do
      before { consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom) }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def consume
            raise SystemExit
          end
        end
      end

      it { expect { consume_with_after.call }.not_to raise_error }

      it "expect to record the failure and engage the retry pause" do
        consume_with_after.call

        expect(client)
          .to have_received(:pause)
          .with(topic.name, first_message.partition, offset, 500)
      end

      # The shutdown escalation itself is handled by the auto-subscribed
      # CriticalErrorsListener (tested in its own spec) reacting to this very event
      it "expect to emit the error on the bus for the critical errors listener" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

        consume_with_after.call

        expect(errors.last.payload[:error]).to be_a(SystemExit)
        expect(errors.last.payload[:type]).to eq("consumer.consume.error")
      end
    end

    context "when there was a non-StandardError in the after-consume flow" do
      before do
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom)
        allow(consumer).to receive(:handle_after_consume).and_raise(NotImplementedError)
      end

      it { expect { consume_with_after.call }.not_to raise_error }

      it "expect to engage the retry pause" do
        consume_with_after.call

        expect(client).to have_received(:pause)
      end

      it "expect to track this with an instrumentation" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

        consume_with_after.call

        expect(errors.last.payload[:error]).to be_a(NotImplementedError)
        expect(errors.last.payload[:type]).to eq("consumer.after_consume.error")
      end
    end

    context "when everything went ok on consume with automatic offset management" do
      before do
        topic.manual_offset_management false
        allow(client).to receive(:mark_as_consumed)
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default)
      end

      it { expect { consumer.on_consume }.not_to raise_error }

      it "expect to run proper instrumentation" do
        Karafka.monitor.subscribe("consumer.consumed") do |event|
          expect(event.payload[:caller]).to eq(consumer)
        end

        consumer.on_consume
      end

      it "expect to never run consumption marking" do
        consume_with_after.call
        expect(client).to have_received(:mark_as_consumed).with(last_message)
      end
    end
  end

  describe "#on_revoked" do
    before { consumer.coordinator.increment(:revoked) }

    context "when everything went ok on revoked" do
      before { consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default) }

      it { expect { consumer.on_revoked }.not_to raise_error }

      it "expect to run proper instrumentation" do
        Karafka.monitor.subscribe("consumer.revoked") do |event|
          expect(event.payload[:caller]).to eq(consumer)
        end

        consumer.on_revoked
      end

      it "expect not to run error instrumentation" do
        Karafka.monitor.subscribe("error.occurred") do |event|
          expect(event.payload[:caller]).not_to eq(consumer)
          expect(event.payload[:error]).not_to be_a(StandardError)
          expect(event.payload[:type]).to eq("consumer.revoked.error")
        end

        consumer.on_revoked
      end
    end

    context "when something goes wrong on revoked" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def revoked
            raise StandardError
          end
        end
      end

      it { expect { consumer.on_revoked }.not_to raise_error }

      it "expect to raise" do
        Karafka.monitor.subscribe("error.occurred") do |event|
          expect(event.payload[:caller]).to eq(consumer)
          expect(event.payload[:error]).to be_a(StandardError)
          expect(event.payload[:type]).to eq("consumer.revoked.error")
        end

        consumer.on_revoked
      end
    end
  end

  describe "#on_idle" do
    before { consumer.coordinator.increment(:idle) }

    context "when everything went ok on idle" do
      it { expect { consumer.on_idle }.not_to raise_error }

      it "expect to run proper instrumentation" do
        events = []
        Karafka.monitor.subscribe("consumer.idle") { |event| events << event }

        consumer.on_idle

        expect(events.size).to eq(1)
        expect(events.first.payload[:caller]).to eq(consumer)
      end

      it "expect not to run error instrumentation" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

        consumer.on_idle

        expect(errors).to be_empty
      end
    end

    context "when something goes wrong on idle" do
      before { allow(consumer).to receive(:handle_idle).and_raise(StandardError) }

      it { expect { consumer.on_idle }.not_to raise_error }

      it "expect to run the error instrumentation" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event }

        consumer.on_idle

        expect(errors.size).to eq(1)
        expect(errors.first.payload[:caller]).to eq(consumer)
        expect(errors.first.payload[:error]).to be_a(StandardError)
        expect(errors.first.payload[:type]).to eq("consumer.idle.error")
      end
    end
  end

  describe "#on_shutdown" do
    before do
      consumer.coordinator.increment(:shutdown)
      consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default)
    end

    context "when everything went ok on shutdown" do
      it { expect { consumer.on_shutdown }.not_to raise_error }

      it "expect to run proper instrumentation" do
        Karafka.monitor.subscribe("consumer.shutdown") do |event|
          expect(event.payload[:caller]).to eq(consumer)
        end

        consumer.on_shutdown
      end

      it "expect not to run error instrumentation" do
        Karafka.monitor.subscribe("error.occurred") do |event|
          expect(event.payload[:caller].object_id).not_to eq(consumer.object_id)
          expect(event.payload[:error]).not_to be_a(StandardError)
          expect(event.payload[:type]).to eq("consumer.shutdown.error")
        end

        consumer.on_shutdown
      end
    end

    context "when something goes wrong on shutdown" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def shutdown
            raise StandardError
          end
        end
      end

      it { expect { consumer.on_shutdown }.not_to raise_error }

      it "expect to run the error instrumentation" do
        Karafka.monitor.subscribe("error.occurred") do |event|
          expect(event.payload[:caller]).to eq(consumer)
          expect(event.payload[:error]).to be_a(StandardError)
          expect(event.payload[:type]).to eq("consumer.shutdown.error")
        end

        consumer.on_shutdown
      end
    end
  end

  describe "#mark_as_consumed" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        allow(client).to receive(:mark_as_consumed).and_return(true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        expect(client).to have_received(:mark_as_consumed).with(last_message)
      end

      it "expect to increase seek_offset" do
        expect(consumer.coordinator.seek_offset).to eq(offset + 1)
      end
    end

    context "when marking as consumed failed" do
      before do
        allow(client).to receive(:mark_as_consumed).and_return(false)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        expect(client).to have_received(:mark_as_consumed).with(last_message)
      end

      it "expect to not increase seek_offset" do
        expect(consumer.coordinator.seek_offset).to eq(-1)
      end
    end

    context "when we try to mark previous message" do
      before do
        allow(client).to receive(:mark_as_consumed).and_return(true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect not to mark as consumed" do
        consumer.send(:mark_as_consumed, first_message)

        expect(client).to have_received(:mark_as_consumed).with(last_message).once
      end
    end

    context "when we try to mark same message twice" do
      before do
        allow(client).to receive(:mark_as_consumed).and_return(true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect not to mark as consumed again" do
        consumer.send(:mark_as_consumed, last_message)

        expect(client).to have_received(:mark_as_consumed).with(last_message).once
      end
    end
  end

  describe "#mark_as_consumed!" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        allow(client).to receive(:mark_as_consumed!).and_return(true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        expect(client).to have_received(:mark_as_consumed!).with(last_message)
      end

      it "expect to increase seek_offset" do
        expect(consumer.coordinator.seek_offset).to eq(offset + 1)
      end
    end

    context "when marking as consumed failed" do
      before do
        allow(client).to receive(:mark_as_consumed!).and_return(false)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        expect(client).to have_received(:mark_as_consumed!).with(last_message)
      end

      it "expect to not increase seek_offset" do
        expect(consumer.coordinator.seek_offset).to eq(-1)
      end
    end

    context "when we try to mark previous message" do
      before do
        allow(client).to receive(:mark_as_consumed!).and_return(true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect not to mark as consumed" do
        consumer.send(:mark_as_consumed!, first_message)

        expect(client).to have_received(:mark_as_consumed!).with(last_message).once
      end
    end

    context "when we try to mark same message twice" do
      before do
        allow(client).to receive(:mark_as_consumed!).and_return(true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect not to mark as consumed again" do
        consumer.send(:mark_as_consumed!, last_message)

        expect(client).to have_received(:mark_as_consumed!).with(last_message).once
      end
    end
  end

  describe "#seek" do
    let(:new_offset) { rand(0.100) }
    let(:seek) { Karafka::Messages::Seek.new(topic.name, 0, new_offset) }

    before do
      consumer.client = client
      consumer.messages = messages

      allow(client).to receive(:seek)

      consumer.send(:seek, new_offset)
    end

    it "expect to forward to client using current execution context data" do
      expect(client).to have_received(:seek).with(seek)
    end
  end

  describe "#pause" do
    before do
      consumer.client = client
      consumer.messages = messages

      allow(coordinator.pause_tracker).to receive(:pause)
      allow(client).to receive(:pause)
    end

    context "when we pause without providing the timeout" do
      let(:expected_args) do
        [
          messages.metadata.topic,
          messages.metadata.partition,
          100,
          500
        ]
      end

      before { consumer.send(:pause, 100) }

      it "expect to pause via client and use pause tracker without any arguments" do
        expect(client).to have_received(:pause).with(*expected_args)
        expect(coordinator.pause_tracker).to have_received(:pause).with(no_args)
      end
    end

    context "when we pause providing the timeout" do
      let(:expected_args) do
        [
          messages.metadata.topic,
          messages.metadata.partition,
          100,
          500
        ]
      end

      before { consumer.send(:pause, 100, 2_000) }

      it "expect to pause via client and use pause tracker with provided timeout" do
        expect(client).to have_received(:pause).with(*expected_args)
        expect(coordinator.pause_tracker).to have_received(:pause).with(2_000)
      end
    end
  end

  describe "#resume" do
    before do
      allow(coordinator.pause_tracker).to receive(:expire)
      coordinator.pause_tracker.pause(1_000)

      consumer.send(:resume)
    end

    it "expect to expire the pause tracker if it was paused" do
      expect(coordinator.pause_tracker).to have_received(:expire)
    end
  end

  describe "#attempt" do
    before { allow(consumer.coordinator.pause_tracker).to receive(:attempt).and_return(1) }

    it "expect to return attempt from the pause tracker" do
      expect(consumer.send(:attempt)).to eq(1)
    end
  end

  # Complex notification tracking is in the integrations
  describe "#on_initialized" do
    it { expect { consumer.on_initialized }.not_to raise_error }

    context "when handle_initialized raises error" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def consume
            self
          end

          def handle_initialized
            raise
          end
        end
      end

      it { expect { consumer.on_initialized }.not_to raise_error }
    end
  end

  describe "#inspect" do
    let(:consumer_id) { "abc123" }
    let(:topic_name) { "test-topic" }
    let(:partition_number) { 5 }
    let(:messages_count) { 10 }

    before do
      allow(consumer).to receive_messages(
        id: consumer_id,
        topic: instance_double(Karafka::Routing::Topic, name: topic_name),
        partition: partition_number
      )

      consumer.messages = messages

      allow(coordinator).to receive(:revoked?).and_return(false)
      allow(messages).to receive(:count).and_return(messages_count)
    end

    it "expect to return formatted string with consumer details" do
      result = consumer.inspect

      expect(result).to include('topic="test-topic"')
      expect(result).to include("partition=5")
      expect(result).to include("used=false")
      expect(result).to include("messages_count=10")
      expect(result).to include("revoked=false")
    end

    it "expect to include object id in hex format" do
      result = consumer.inspect
      expected_object_id = format("%#x", consumer.object_id)

      expect(result).to include(expected_object_id)
    end

    context "when topic is nil" do
      before { allow(consumer).to receive(:topic).and_return(nil) }

      it "expect to handle nil topic gracefully" do
        result = consumer.inspect

        expect(result).to include("topic=nil")
        expect { consumer.inspect }.not_to raise_error
      end
    end

    context "when messages is nil" do
      before { consumer.messages = nil }

      it "expect to handle nil messages gracefully" do
        result = consumer.inspect

        expect(result).to include("messages_count=")
        expect { consumer.inspect }.not_to raise_error
      end
    end

    context "when coordinator is nil" do
      before { consumer.coordinator = nil }

      it "expect to handle nil coordinator gracefully" do
        result = consumer.inspect

        expect(result).to include("revoked=")
        expect { consumer.inspect }.not_to raise_error
      end
    end

    context "when consumer is not used" do
      before { allow(consumer).to receive(:used?).and_return(false) }

      it "expect to show used=false" do
        result = consumer.inspect

        expect(result).to include("used=false")
      end
    end

    context "when partition is revoked" do
      before { allow(coordinator).to receive(:revoked?).and_return(true) }

      it "expect to show revoked=true" do
        result = consumer.inspect

        expect(result).to include("revoked=true")
      end
    end

    context "when messages collection is empty" do
      before { allow(messages).to receive(:count).and_return(0) }

      it "expect to show messages_count=0" do
        result = consumer.inspect

        expect(result).to include("messages_count=0")
      end
    end

    it "expect to not call inspect on nested objects" do
      allow(messages).to receive(:inspect)
      allow(client).to receive(:inspect) if defined?(client)
      allow(coordinator).to receive(:inspect)

      # Ensure we don't accidentally call inspect on potentially large objects
      consumer.inspect

      expect(messages).not_to have_received(:inspect)
      expect(client).not_to have_received(:inspect) if defined?(client)
      expect(coordinator).not_to have_received(:inspect)
    end

    it "expect to be safe for logging without performance issues" do
      # This test ensures the inspect method completes quickly
      start_time = Time.now
      consumer.inspect
      end_time = Time.now

      # Loose bound so GC or JIT pauses (seen on JRuby) do not fail it
      expect(end_time - start_time).to be < 0.1
    end
  end
end
