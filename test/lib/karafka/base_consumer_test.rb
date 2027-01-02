# frozen_string_literal: true

describe_current do
  let(:consumer) do
    instance = working_class.new
    instance.coordinator = coordinator
    instance.singleton_class.include Karafka::Processing::ConsumerGroups::Strategies::Default
    instance
  end

  it "expect Karafka::BaseConsumer to alias Karafka::Consumers::ConsumerGroup" do
    assert_same Karafka::Consumers::ConsumerGroup, described_class
  end

  %i[pause resume seek revoked? retrying? attempt retry_after_pause].each do |method_name|
    it "expect ##{method_name} to be private" do
      assert_same true, described_class.private_method_defined?(method_name)
      assert_same false, consumer.respond_to?(method_name)
    end
  end

  it "expect to be a consumer-group consumer" do
    assert_equal :consumer, consumer.group_type
    assert_same true, consumer.consumer_group?
    assert_same false, consumer.share_group?
  end

  let(:coordinator) { build(:processing_coordinator, seek_offset: -1) }
  let(:topic) { coordinator.topic }
  let(:client) do
    stub(assignment_lost?: false)
      .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
  end
  let(:first_message) do
    stub(offset: offset, partition: 0).responds_like_instance_of(Karafka::Messages::Message)
  end
  let(:last_message) do
    stub(offset: offset, partition: 0).responds_like_instance_of(Karafka::Messages::Message)
  end
  let(:offset) { 123 }

  let(:messages) do
    stub(
      first: first_message,
      last: last_message,
      metadata: Karafka::Messages::BatchMetadata.new(
        topic: topic.name,
        partition: 0,
        processed_at: Time.now
      )
    ).responds_like_instance_of(Karafka::Messages::Messages)
  end

  let(:working_class) do
    ClassBuilder.inherit(described_class) do
      attr_reader :consumed

      def consume
        self
      end
    end
  end

  let(:calls) { Hash.new { |hash, key| hash[key] = [] } }

  before { track(client, :pause, true) }

  # Collects the arguments of each call
  def track(object, method_name, result = nil)
    object
      .stubs(method_name)
      .with { |*args| calls[[object, method_name]] << args }
      .returns(result)
  end

  def collect_events(event_name)
    events = []
    Karafka.monitor.subscribe(event_name) { |event| events << event }
    events
  end

  it { assert_same false, consumer.send(:used?) }

  describe "#consume" do
    let(:working_class) { ClassBuilder.inherit(described_class) }

    it { assert_raises(NotImplementedError) { consumer.send(:consume) } }
  end

  describe "ownership result contracts" do
    let(:marking_message) do
      stub(offset: 200).responds_like_instance_of(Karafka::Messages::Message)
    end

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
            client.stubs(method).returns(false)
            client.stubs(:assignment_lost?).returns(true)
          end

          it "expect false (never the revocation status) and a revoked coordinator" do
            assert_same false, consumer.public_send(method, marking_message)
            assert_same true, coordinator.revoked?
          end

          it "expect not to advance the seek offset" do
            consumer.public_send(method, marking_message)

            assert_equal 100, consumer.seek_offset
          end
        end

        context "when the client marking succeeds" do
          before { client.stubs(method).returns(true) }

          it "expect true and an advanced seek offset" do
            assert_same true, consumer.public_send(method, marking_message)
            assert_equal 201, consumer.seek_offset
          end
        end
      end
    end

    describe "#commit_offsets!" do
      context "when the client commit fails due to ownership loss" do
        before do
          client.stubs(commit_offsets: false, assignment_lost?: true)
        end

        it "expect false (never the revocation status) and a revoked coordinator" do
          assert_same false, consumer.commit_offsets!
          assert_same true, coordinator.revoked?
        end
      end

      context "when the client commit fails but the partition was retained" do
        before do
          client.stubs(commit_offsets: false, assignment_lost?: false)
        end

        it "expect false - a failed commit must never report fencing success" do
          assert_same false, consumer.commit_offsets!
        end
      end

      context "when the client commit succeeds" do
        before { client.stubs(:commit_offsets).returns(true) }

        it { assert_same true, consumer.commit_offsets! }
      end

      context "when the client checks the partition ownership" do
        let(:coordinator) { build(:processing_coordinator, seek_offset: -1, partition: 3) }

        before { track(client, :commit_offsets, true) }

        it "expect to give it the topic and partition of this consumer" do
          consumer.commit_offsets!
          consumer.commit_offsets

          assert_equal(
            [
              [{ async: false, topic: topic.name, partition: 3 }],
              [{ async: true, topic: topic.name, partition: 3 }]
            ],
            calls[[client, :commit_offsets]]
          )
        end
      end

      context "when the partition was already revoked" do
        before do
          coordinator.revoke
          track(client, :commit_offsets)
        end

        it "expect false without a commit attempt" do
          assert_same false, consumer.commit_offsets!
          assert_empty calls[[client, :commit_offsets]]
        end
      end
    end
  end

  describe "#critical_error?" do
    it { assert_same false, consumer.send(:critical_error?, nil) }
    it { assert_same false, consumer.send(:critical_error?, StandardError.new) }
    it { assert_same true, consumer.send(:critical_error?, SystemExit.new) }
    it { assert_same true, consumer.send(:critical_error?, NoMemoryError.new) }

    context "when a user-defined class is configured as critical" do
      let(:custom_error) { Class.new(StandardError) }

      before { consumer.stubs(:critical_errors).returns([custom_error]) }

      it { assert_same true, consumer.send(:critical_error?, custom_error.new) }
      it { assert_same false, consumer.send(:critical_error?, SystemExit.new) }
    end
  end

  describe "#messages" do
    before { consumer.messages = messages }

    it { assert_equal messages, consumer.messages }
  end

  describe "#client" do
    before { consumer.client = client }

    it "expect to return current persisted client" do
      assert_equal client, consumer.client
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
      track(coordinator.pause_tracker, :pause)
    end

    context "when everything went ok on consume with manual offset management" do
      before do
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom)
        topic.manual_offset_management true
      end

      it { consume_with_after.call }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consume_with_after.call

        assert_equal [consumer], events.map { |event| event.payload[:caller] }
      end

      it "expect to never run consumption marking" do
        track(consumer, :mark_as_consumed)
        consume_with_after.call

        assert_empty calls[[consumer, :mark_as_consumed]]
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

      it { consume_with_after.call }

      it "expect to pause based on the first message ever received" do
        consume_with_after.call

        assert_equal(
          [[topic.name, first_message.partition, offset, 500]],
          calls[[client, :pause]]
        )
      end

      it "expect to pause with time tracker" do
        consume_with_after.call

        assert_equal 1, calls[[coordinator.pause_tracker, :pause]].size
      end

      it "expect to track this with an instrumentation" do
        errors = collect_events("error.occurred")

        consume_with_after.call

        assert_equal 1, errors.size
        assert_equal consumer, errors.first.payload[:caller]
        assert_kind_of StandardError, errors.first.payload[:error]
        assert_equal "consumer.consume.error", errors.first.payload[:type]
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

      it { consume_with_after.call }

      it "expect to record the failure and engage the retry pause" do
        consume_with_after.call

        assert_equal(
          [[topic.name, first_message.partition, offset, 500]],
          calls[[client, :pause]]
        )
      end

      it "expect to track this with an instrumentation" do
        errors = collect_events("error.occurred")

        consume_with_after.call

        assert_kind_of NotImplementedError, errors.last.payload[:error]
        assert_equal "consumer.consume.error", errors.last.payload[:type]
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

      it { consume_with_after.call }

      it "expect to record the failure and engage the retry pause" do
        consume_with_after.call

        assert_equal(
          [[topic.name, first_message.partition, offset, 500]],
          calls[[client, :pause]]
        )
      end

      # The shutdown escalation itself is handled by the auto-subscribed
      # CriticalErrorsListener (tested in its own spec) reacting to this very event
      it "expect to emit the error on the bus for the critical errors listener" do
        errors = collect_events("error.occurred")

        consume_with_after.call

        assert_kind_of SystemExit, errors.last.payload[:error]
        assert_equal "consumer.consume.error", errors.last.payload[:type]
      end
    end

    context "when there was a non-StandardError in the after-consume flow" do
      before do
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom)
        consumer.stubs(:handle_after_consume).raises(NotImplementedError)
      end

      it { consume_with_after.call }

      it "expect to engage the retry pause" do
        consume_with_after.call

        assert_equal 1, calls[[client, :pause]].size
      end

      it "expect to track this with an instrumentation" do
        errors = collect_events("error.occurred")

        consume_with_after.call

        assert_kind_of NotImplementedError, errors.last.payload[:error]
        assert_equal "consumer.after_consume.error", errors.last.payload[:type]
      end
    end

    context "when everything went ok on consume with automatic offset management" do
      before do
        topic.manual_offset_management false
        track(client, :mark_as_consumed)
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default)
      end

      it { consumer.on_consume }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consumer.on_consume

        assert_equal [consumer], events.map { |event| event.payload[:caller] }
      end

      it "expect to run consumption marking" do
        consume_with_after.call

        assert_equal [[last_message]], calls[[client, :mark_as_consumed]]
      end
    end
  end

  describe "#on_wrap" do
    let(:errors) { collect_events("error.occurred") }
    let(:error_types) { errors.map { |event| event.payload[:type] } }
    let(:pauses) { calls[[client, :pause]] }

    # Same order of operations as in the worker. The hooks raise in the places of user code
    def run_job(before: nil, around_start: nil, around_end: nil, after: nil)
      consumer.on_wrap(:consume) do
        before&.call
        consumer.on_before_consume
        around_start&.call
        consumer.on_consume
        around_end&.call
        consumer.on_after_consume
        after&.call
      end
    end

    def define_wrap(&code)
      consumer.define_singleton_method(:wrap) { |_action, &block| code.call(block) }
    end

    def assert_consumption_failed
      assert_same true, coordinator.failure?
      assert_equal 1, coordinator.pause_tracker.attempt
      assert_equal [[topic.name, first_message.partition, offset, 1_000]], pauses
      assert_job_released
    end

    def assert_consumption_succeeded
      assert_same false, coordinator.failure?
      assert_same true, coordinator.success?
      assert_equal 0, coordinator.pause_tracker.attempt
      assert_empty pauses
      assert_job_released
    end

    # The coordinator refuses to release a job that is already released
    def assert_job_released
      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) do
        coordinator.decrement(:consume)
      end
    end

    before do
      errors
      coordinator.seek_offset = offset
      consumer.client = client
      consumer.messages = messages
      consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Mom)
    end

    context "when nothing raises" do
      it "expect to consume the batch and report nothing" do
        run_job

        assert_consumption_succeeded
        assert_empty errors
      end
    end

    context "when a user #wrap raises before the yield" do
      before { define_wrap { |_block| raise(StandardError, "wrap") } }

      it "expect to fail the consumption and report the error once" do
        run_job

        assert_consumption_failed
        assert_equal ["consumer.wrap.error"], error_types
        assert_equal "wrap", errors.first.payload[:error].message
      end

      it "expect to record the error as the cause of the failure" do
        run_job

        assert_same errors.first.payload[:error], coordinator.consumption(consumer).cause
      end
    end

    context "when a user #wrap raises a non-StandardError before the yield" do
      before { define_wrap { |_block| raise(NotImplementedError) } }

      it "expect to fail the consumption and leave the reporting to the worker" do
        assert_raises(NotImplementedError) { run_job }

        assert_consumption_failed
        assert_empty errors
      end
    end

    context "when a user #wrap does not yield" do
      before { define_wrap { |_block| nil } }

      it "expect to fail the consumption and report the missing yield" do
        run_job

        assert_consumption_failed
        assert_equal ["consumer.wrap.error"], error_types
        assert_kind_of Karafka::Errors::WrapWithoutYieldError, errors.first.payload[:error]
        assert_equal consumer.class.to_s, errors.first.payload[:error].message
      end
    end

    %i[before around_start].each do |place|
      context "when other user code raises in #{place}" do
        it "expect to fail the consumption and report the error once" do
          run_job(place => -> { raise(StandardError, "user code") })

          assert_consumption_failed
          assert_equal ["consumer.wrap.error"], error_types
          assert_equal "user code", errors.first.payload[:error].message
        end

        it "expect to fail the consumption on a non-StandardError and leave it to the worker" do
          assert_raises(NotImplementedError) do
            run_job(place => -> { raise(NotImplementedError) })
          end

          assert_consumption_failed
          assert_empty errors
        end

        it "expect to fail the consumption while still in the user #wrap" do
          failed_in_wrap = nil

          define_wrap do |block|
            block.call
          ensure
            failed_in_wrap = pauses.size
          end

          assert_raises(NotImplementedError) do
            run_job(place => -> { raise(NotImplementedError) })
          end

          assert_equal 1, failed_in_wrap
        end
      end
    end

    %i[around_end after].each do |place|
      context "when other user code raises in #{place} of a consumed batch" do
        it "expect to only report it" do
          run_job(place => -> { raise(StandardError) })

          assert_consumption_succeeded
          assert_equal ["consumer.wrap.error"], error_types
        end
      end
    end

    context "when #on_before_consume itself raises" do
      before { consumer.stubs(:handle_before_consume).raises(StandardError) }

      it "expect to fail the consumption and report the error once" do
        run_job

        assert_same true, coordinator.failure?
        assert_equal 1, pauses.size
        assert_job_released
        assert_equal ["consumer.wrap.error"], error_types
      end
    end

    context "when the after consume flow raises for a batch that failed before #consume" do
      before { consumer.stubs(:handle_after_consume).raises(StandardError, "dispatch") }

      it "expect to report both errors and retry the batch when #wrap raised" do
        define_wrap { |_block| raise(StandardError) }
        run_job

        assert_consumption_failed
        assert_equal %w[consumer.after_consume.error consumer.wrap.error], error_types
      end

      it "expect to report both errors and retry the batch when other user code raised" do
        run_job(before: -> { raise(StandardError) })

        assert_consumption_failed
        assert_equal %w[consumer.after_consume.error consumer.wrap.error], error_types
      end
    end

    context "when a user #wrap raises while it handles an error from its block" do
      before do
        define_wrap do |block|
          block.call
        rescue
          raise(StandardError, "wrap")
        end
      end

      it "expect to fail the consumption once and report the last error with its cause" do
        run_job(before: -> { raise(StandardError, "user code") })

        assert_consumption_failed
        assert_equal ["wrap"], errors.map { |event| event.payload[:error].message }
        assert_equal "user code", errors.first.payload[:error].cause.message
      end
    end

    context "when a user #wrap rescues an error from its block" do
      before do
        define_wrap do |block|
          block.call
        rescue
          nil
        end
      end

      it "expect to fail the consumption and report the error once" do
        run_job(before: -> { raise(StandardError, "user code") })

        assert_consumption_failed
        assert_equal ["user code"], errors.map { |event| event.payload[:error].message }
      end
    end

    context "when a user #wrap rescues an error from its block and yields again" do
      before do
        define_wrap do |block|
          block.call
        rescue
          block.call
        end
      end

      it "expect not to run the finished flow again" do
        runs = 0

        run_job(
          before: lambda do
            runs += 1
            raise(StandardError) if runs == 1
          end
        )

        assert_equal 1, runs
        assert_consumption_failed
        assert_equal ["consumer.wrap.error"], error_types
      end
    end

    context "when a user #wrap raises after the yield" do
      before do
        define_wrap do |block|
          block.call
          raise StandardError
        end
      end

      it "expect to only report it, as the batch was processed" do
        run_job

        assert_consumption_succeeded
        assert_equal ["consumer.wrap.error"], error_types
      end

      it "expect not to report again the error of a failed batch" do
        run_job(before: -> { raise(StandardError) })

        assert_consumption_failed
        assert_equal ["consumer.wrap.error"], error_types
      end
    end

    context "when an error subscriber raises on the wrap error" do
      before do
        define_wrap { |_block| raise(StandardError) }
        Karafka.monitor.subscribe("error.occurred") { |_event| raise(StandardError, "subscriber") }
      end

      it "expect to fail the consumption" do
        assert_raises(StandardError) { run_job }

        assert_consumption_failed
      end
    end

    context "when #consume raises and its error subscriber raises as well" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def consume
            raise StandardError
          end
        end
      end

      before do
        Karafka.monitor.subscribe("error.occurred") do |event|
          raise(StandardError) if event[:type] == "consumer.consume.error"
        end
      end

      it "expect to pause on the batch" do
        run_job

        assert_consumption_failed
      end
    end

    context "when the same consumer gets a good batch after a failed one" do
      let(:next_metadata) do
        Karafka::Messages::BatchMetadata.new(
          topic: topic.name,
          partition: 0,
          processed_at: Time.now
        )
      end

      it "expect to consume it" do
        run_job(before: -> { raise(StandardError) })
        pauses.clear
        coordinator.start([first_message])
        coordinator.increment(:consume)
        consumer.messages = Karafka::Messages::Messages.new([last_message], next_metadata)
        run_job

        assert_consumption_succeeded
      end
    end

    context "when a user #wrap does not yield for an action other than consume" do
      before { define_wrap { |_block| nil } }

      it "expect not to fail the consumption" do
        consumer.on_wrap(:shutdown) { nil }

        assert_empty errors
        assert_same false, coordinator.failure?
      end
    end
  end

  describe "#on_revoked" do
    before { consumer.coordinator.increment(:revoked) }

    context "when everything went ok on revoked" do
      before { consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default) }

      it { consumer.on_revoked }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.revoked")

        consumer.on_revoked

        assert_equal [consumer], events.map { |event| event.payload[:caller] }
      end

      it "expect not to run error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_revoked

        assert_empty errors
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

      it { consumer.on_revoked }

      it "expect to raise" do
        errors = collect_events("error.occurred")

        consumer.on_revoked

        assert_equal 1, errors.size
        assert_equal consumer, errors.first.payload[:caller]
        assert_kind_of StandardError, errors.first.payload[:error]
        assert_equal "consumer.revoked.error", errors.first.payload[:type]
      end
    end
  end

  describe "#on_idle" do
    before { consumer.coordinator.increment(:idle) }

    context "when everything went ok on idle" do
      it { consumer.on_idle }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.idle")

        consumer.on_idle

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect not to run error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_idle

        assert_empty errors
      end
    end

    context "when something goes wrong on idle" do
      before { consumer.stubs(:handle_idle).raises(StandardError) }

      it { consumer.on_idle }

      it "expect to run the error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_idle

        assert_equal 1, errors.size
        assert_equal consumer, errors.first.payload[:caller]
        assert_kind_of StandardError, errors.first.payload[:error]
        assert_equal "consumer.idle.error", errors.first.payload[:type]
      end
    end
  end

  describe "#on_shutdown" do
    before do
      consumer.coordinator.increment(:shutdown)
      consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default)
    end

    context "when everything went ok on shutdown" do
      it { consumer.on_shutdown }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.shutdown")

        consumer.on_shutdown

        assert_equal [consumer], events.map { |event| event.payload[:caller] }
      end

      it "expect not to run error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_shutdown

        assert_empty errors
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

      it { consumer.on_shutdown }

      it "expect to run the error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_shutdown

        assert_equal 1, errors.size
        assert_equal consumer, errors.first.payload[:caller]
        assert_kind_of StandardError, errors.first.payload[:error]
        assert_equal "consumer.shutdown.error", errors.first.payload[:type]
      end
    end
  end

  describe "#mark_as_consumed" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        track(client, :mark_as_consumed, true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message]], calls[[client, :mark_as_consumed]]
      end

      it "expect to increase seek_offset" do
        assert_equal offset + 1, consumer.coordinator.seek_offset
      end
    end

    context "when marking as consumed failed" do
      before do
        track(client, :mark_as_consumed, false)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message]], calls[[client, :mark_as_consumed]]
      end

      it "expect to not increase seek_offset" do
        assert_equal(-1, consumer.coordinator.seek_offset)
      end
    end

    context "when we try to mark previous message" do
      before do
        track(client, :mark_as_consumed, true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect not to mark as consumed" do
        consumer.send(:mark_as_consumed, first_message)

        assert_equal [[last_message]], calls[[client, :mark_as_consumed]]
      end
    end

    context "when we try to mark same message twice" do
      before do
        track(client, :mark_as_consumed, true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect not to mark as consumed again" do
        consumer.send(:mark_as_consumed, last_message)

        assert_equal [[last_message]], calls[[client, :mark_as_consumed]]
      end
    end
  end

  describe "#mark_as_consumed!" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        track(client, :mark_as_consumed!, true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message]], calls[[client, :mark_as_consumed!]]
      end

      it "expect to increase seek_offset" do
        assert_equal offset + 1, consumer.coordinator.seek_offset
      end
    end

    context "when marking as consumed failed" do
      before do
        track(client, :mark_as_consumed!, false)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message]], calls[[client, :mark_as_consumed!]]
      end

      it "expect to not increase seek_offset" do
        assert_equal(-1, consumer.coordinator.seek_offset)
      end
    end

    context "when we try to mark previous message" do
      before do
        track(client, :mark_as_consumed!, true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect not to mark as consumed" do
        consumer.send(:mark_as_consumed!, first_message)

        assert_equal [[last_message]], calls[[client, :mark_as_consumed!]]
      end
    end

    context "when we try to mark same message twice" do
      before do
        track(client, :mark_as_consumed!, true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect not to mark as consumed again" do
        consumer.send(:mark_as_consumed!, last_message)

        assert_equal [[last_message]], calls[[client, :mark_as_consumed!]]
      end
    end
  end

  describe "#seek" do
    let(:new_offset) { rand(1..100) }
    let(:seek) { Karafka::Messages::Seek.new(topic.name, 0, new_offset) }

    before do
      consumer.client = client
      consumer.messages = messages

      track(client, :seek)

      consumer.send(:seek, new_offset)
    end

    it "expect to forward to client using current execution context data" do
      assert_equal [[seek]], calls[[client, :seek]]
    end
  end

  describe "#pause" do
    before do
      consumer.client = client
      consumer.messages = messages

      track(coordinator.pause_tracker, :pause)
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
        assert_equal [expected_args], calls[[client, :pause]]
        assert_equal [[]], calls[[coordinator.pause_tracker, :pause]]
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
        assert_equal [expected_args], calls[[client, :pause]]
        assert_equal [[2_000]], calls[[coordinator.pause_tracker, :pause]]
      end
    end
  end

  describe "#resume" do
    before do
      track(coordinator.pause_tracker, :expire)
      coordinator.pause_tracker.pause(1_000)

      consumer.send(:resume)
    end

    it "expect to expire the pause tracker if it was paused" do
      assert_equal 1, calls[[coordinator.pause_tracker, :expire]].size
    end
  end

  describe "#attempt" do
    before { consumer.coordinator.pause_tracker.stubs(:attempt).returns(1) }

    it "expect to return attempt from the pause tracker" do
      assert_equal 1, consumer.send(:attempt)
    end
  end

  # Complex notification tracking is in the integrations
  describe "#on_initialized" do
    it { consumer.on_initialized }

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

      it { consumer.on_initialized }
    end
  end

  describe "#inspect" do
    let(:consumer_id) { "abc123" }
    let(:topic_name) { "test-topic" }
    let(:partition_number) { 5 }
    let(:messages_count) { 10 }

    before do
      consumer.stubs(
        id: consumer_id,
        topic: stub(name: topic_name).responds_like_instance_of(Karafka::Routing::Topic),
        partition: partition_number
      )

      consumer.messages = messages

      coordinator.stubs(:revoked?).returns(false)
      messages.stubs(:count).returns(messages_count)
    end

    it "expect to return formatted string with consumer details" do
      result = consumer.inspect

      assert_includes result, 'topic="test-topic"'
      assert_includes result, "partition=5"
      assert_includes result, "used=false"
      assert_includes result, "messages_count=10"
      assert_includes result, "revoked=false"
    end

    it "expect to include object id in hex format" do
      result = consumer.inspect
      expected_object_id = format("%#x", consumer.object_id)

      assert_includes result, expected_object_id
    end

    context "when topic is nil" do
      before { consumer.stubs(:topic).returns(nil) }

      it "expect to handle nil topic gracefully" do
        result = consumer.inspect

        assert_includes result, "topic=nil"
      end
    end

    context "when messages is nil" do
      before { consumer.messages = nil }

      it "expect to handle nil messages gracefully" do
        result = consumer.inspect

        assert_includes result, "messages_count="
      end
    end

    context "when coordinator is nil" do
      before { consumer.coordinator = nil }

      it "expect to handle nil coordinator gracefully" do
        result = consumer.inspect

        assert_includes result, "revoked="
      end
    end

    context "when consumer is not used" do
      before { consumer.stubs(:used?).returns(false) }

      it "expect to show used=false" do
        result = consumer.inspect

        assert_includes result, "used=false"
      end
    end

    context "when partition is revoked" do
      before { coordinator.stubs(:revoked?).returns(true) }

      it "expect to show revoked=true" do
        result = consumer.inspect

        assert_includes result, "revoked=true"
      end
    end

    context "when messages collection is empty" do
      before { messages.stubs(:count).returns(0) }

      it "expect to show messages_count=0" do
        result = consumer.inspect

        assert_includes result, "messages_count=0"
      end
    end

    it "expect to not call inspect on nested objects" do
      # Ensure we don't accidentally call inspect on potentially large objects
      messages.expects(:inspect).never
      client.expects(:inspect).never
      coordinator.expects(:inspect).never

      consumer.client = client
      consumer.inspect
    end

    it "expect to be safe for logging without performance issues" do
      # This test ensures the inspect method completes quickly
      start_time = Time.now
      consumer.inspect
      end_time = Time.now

      # Loose bound so GC or JIT pauses (seen on JRuby) do not fail it
      assert_operator end_time - start_time, :<, 0.1
    end
  end
end
