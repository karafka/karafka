# frozen_string_literal: true

RSpec.describe_current do
  subject(:client) { described_class.new(subscription_group, -> { true }) }

  let(:subscription_group) { build(:routing_subscription_group) }

  describe "#name" do
    let(:client_id) { SecureRandom.hex(6) }
    let(:start_nr) { client.name.split("-").last.to_i }

    before do
      Karafka::App.config.client_id = client_id
      client.send(:kafka)
    end

    after do
      client.stop
      client.send(:kafka).close
    end

    # Kafka counts all the consumers one after another, that is why we need to check it in one
    # spec
    it "expect to give it proper names within the lifecycle" do
      expect(client.name).to eq("#{Karafka::App.config.client_id}#consumer-#{start_nr}")
      client.reset
      client.send(:kafka)
      expect(client.name).to eq("#{Karafka::App.config.client_id}#consumer-#{start_nr + 1}")
      client.stop
      client.send(:kafka)
      expect(client.name).to eq("#{Karafka::App.config.client_id}#consumer-#{start_nr + 2}")
    end
  end

  describe "#stop" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }
    let(:full) { instance_double(Rdkafka::Consumer::TopicPartitionList, empty?: false) }
    let(:none) { instance_double(Rdkafka::Consumer::TopicPartitionList, empty?: true) }

    before do
      allow(client).to receive(:build_consumer).and_return(kafka)
      allow(kafka).to receive_messages(
        start: nil, name: "test-consumer", unsubscribe: nil, close: nil, events_poll: nil
      )
      allow(kafka).to receive(:assignment).and_return(full, none)
      allow(client).to receive(:ping)
      allow(client).to receive(:sleep)

      client.events_poll
    end

    context "when the member id is cleared only after the assignment is empty" do
      before { allow(kafka).to receive(:member_id).and_return("member-1", "member-1", "") }

      it "expect to keep pinging until the member id is cleared and only then close" do
        client.stop

        expect(client).to have_received(:ping).twice
        expect(kafka).to have_received(:close).once
      end
    end

    context "when the KIP-848 consumer protocol is used" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          allow(sub_group)
            .to receive(:kafka)
            .and_return(sub_group.kafka.merge("group.protocol": "consumer"))
        end
      end

      before { allow(kafka).to receive(:member_id).and_return("client-generated-id") }

      it "expect not to wait for the member id that this protocol keeps after the leave" do
        client.stop

        expect(kafka).not_to have_received(:member_id)
        expect(client).not_to have_received(:ping)
        expect(kafka).to have_received(:close).once
      end
    end

    context "when the member id is never cleared" do
      before do
        allow(kafka).to receive(:member_id).and_return("member-1")
        allow(client).to receive(:shutdown_timeout).and_return(0)
      end

      it "expect to still close within the unsubscribe time cap" do
        client.stop

        expect(kafka).to have_received(:close).once
      end
    end
  end

  describe "#assignment" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }

    before do
      allow(client).to receive(:kafka).and_return(kafka)
      allow(kafka).to receive(:assignment)
    end

    it "expect to delegate to client" do
      client.assignment

      expect(kafka).to have_received(:assignment)
    end
  end

  describe "#assignment_lost?" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }

    before do
      allow(client).to receive(:kafka).and_return(kafka)
      allow(kafka).to receive(:assignment_lost?)
    end

    it "expect to delegate to client" do
      client.assignment_lost?

      expect(kafka).to have_received(:assignment_lost?)
    end
  end

  describe "#query_watermark_offsets" do
    let(:topic) { "test_topic" }
    let(:partition) { 0 }
    let(:watermark_offsets) { [100, 200] }
    let(:kafka) { instance_double(Rdkafka::Consumer) }

    before do
      allow(client).to receive(:build_consumer).and_return(kafka)
      allow(kafka).to receive_messages(
        start: nil,
        name: "test-consumer",
        query_watermark_offsets: watermark_offsets
      )

      client.send(:kafka)
    end

    it "expect to delegate to wrapped kafka" do
      result = client.query_watermark_offsets(topic, partition)
      expect(result).to eq(watermark_offsets)
    end
  end

  describe "#read_partition_offsets" do
    let(:specs) { { "test_topic" => [{ partition: 0, offset: :latest }] } }
    let(:offsets) { [{ topic: "test_topic", partition: 0, offset: 10 }] }
    let(:kafka) { instance_double(Rdkafka::Consumer) }
    let(:handle) { instance_double(Rdkafka::Admin::ListOffsetsHandle) }
    let(:report) { instance_double(Rdkafka::Admin::ListOffsetsReport, offsets: offsets) }

    before do
      allow(client).to receive(:build_consumer).and_return(kafka)
      allow(kafka).to receive_messages(
        start: nil,
        name: "test-consumer",
        list_offsets: handle
      )
      allow(handle).to receive(:wait).and_return(report)

      client.send(:kafka)
    end

    it "expect to return the resolved offsets" do
      expect(client.read_partition_offsets(specs)).to eq(offsets)
    end

    context "when the isolation level is not configured" do
      it "expect to resolve them with the librdkafka default of read_committed" do
        client.read_partition_offsets(specs)

        expect(kafka)
          .to have_received(:list_offsets)
          .with(specs, isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED)
      end
    end

    context "when the consumer reads uncommitted" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          allow(sub_group)
            .to receive(:kafka)
            .and_return(sub_group.kafka.merge("isolation.level": "read_uncommitted"))
        end
      end

      it "expect to resolve them with the read_uncommitted level" do
        client.read_partition_offsets(specs)

        expect(kafka)
          .to have_received(:list_offsets)
          .with(specs, isolation_level: Karafka::Admin::IsolationLevels::READ_UNCOMMITTED)
      end
    end
  end

  describe "#events_poll" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }

    before do
      allow(client).to receive(:kafka).and_return(kafka)
    end

    context "when safe is false and rdkafka raises" do
      before do
        allow(kafka).to receive(:events_poll).and_raise(Rdkafka::RdkafkaError.new(0))
      end

      it "expect to raise the error" do
        expect { client.events_poll }.to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when safe is true and rdkafka raises" do
      before do
        allow(kafka).to receive(:events_poll).and_raise(Rdkafka::RdkafkaError.new(0))
      end

      it "expect to swallow the error" do
        expect { client.events_poll(safe: true) }.not_to raise_error
      end

      it "expect to return nil" do
        expect(client.events_poll(safe: true)).to be_nil
      end
    end

    context "when no error occurs" do
      before do
        allow(kafka).to receive(:events_poll)
      end

      it "expect to instrument the event" do
        expect(Karafka.monitor).to receive(:instrument).with(
          "client.events_poll",
          caller: client,
          subscription_group: subscription_group
        )

        client.events_poll
      end
    end
  end

  describe "#batch_poll" do
    let(:kafka) { instance_double(Rdkafka::Consumer, events_poll: nil) }
    let(:topic_name) { SecureRandom.hex(6) }
    let(:error) { Rdkafka::RdkafkaError.new(3, details: { topic: topic_name }) }

    before do
      allow(client).to receive(:kafka).and_return(kafka)
      allow(subscription_group).to receive(:max_wait_time).and_return(100)
      allow(kafka).to receive(:poll).and_raise(error)
      allow(Karafka.monitor).to receive(:instrument).and_call_original
    end

    [true, "true"].each do |auto_create|
      context "when subscribed topic does not exist and auto creation is #{auto_create.inspect}" do
        # Auto creation is resolved when the client is built, so we stub it before that
        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            allow(group).to receive(:kafka)
              .and_return(group.kafka.merge("allow.auto.create.topics": auto_create))
          end
        end

        before do
          client.batch_poll
        end

        it "expect to instrument the unknown topic event" do
          expect(Karafka.monitor).to have_received(:instrument).with(
            "client.topics.unknown",
            caller: client,
            subscription_group: subscription_group,
            topic: topic_name,
            error: error
          ).at_least(:once)
        end

        it "expect not to report it as an error" do
          expect(Karafka.monitor).not_to have_received(:instrument).with("error.occurred", any_args)
        end
      end
    end

    [false, "false"].each do |auto_create|
      context "when subscribed topic does not exist and auto creation is #{auto_create.inspect}" do
        # Auto creation is resolved when the client is built, so we stub it before that
        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            allow(group).to receive(:kafka)
              .and_return(group.kafka.merge("allow.auto.create.topics": auto_create))
          end
        end

        before do
          # Not running, so the error is not retried
          client.batch_poll
        rescue Rdkafka::RdkafkaError
          nil
        end

        it "expect to raise the error" do
          expect { client.batch_poll }.to raise_error(error)
        end

        it "expect not to instrument the unknown topic event" do
          expect(Karafka.monitor)
            .not_to have_received(:instrument).with("client.topics.unknown", any_args)
        end

        it "expect to report it as an error" do
          expect(Karafka.monitor).to have_received(:instrument).with(
            "error.occurred",
            caller: client,
            error: error,
            type: "connection.client.poll.error"
          ).at_least(:once)
        end
      end
    end

    context "when a retryable error is raised once" do
      before do
        # Long enough for a retry
        allow(subscription_group).to receive(:max_wait_time).and_return(1_000)
        allow(kafka).to receive(:poll).and_invoke(->(_) { raise error }, ->(_) {})

        client.batch_poll
      end

      context "when a message cannot be built and the retry skips it" do
        let(:error) do
          # -199 is bad_msg
          Rdkafka::RdkafkaError.new(-199, details: { topic: topic_name, partition: 0, offset: 2 })
        end

        it "expect to report it as an error with its details" do
          expect(Karafka.monitor).to have_received(:instrument).with(
            "error.occurred",
            caller: client,
            error: error,
            type: "connection.client.poll.error"
          ).once
        end

        it "expect to retry the poll" do
          expect(kafka).to have_received(:poll).at_least(:twice)
        end
      end

      context "when a partition error (msg_size_too_large) has no message position" do
        let(:error) do
          # 10 is msg_size_too_large
          Rdkafka::RdkafkaError.new(
            10,
            details: { topic: topic_name, partition: 0, offset: Rdkafka::Bindings::RD_KAFKA_OFFSET_INVALID }
          )
        end

        it "expect to report it as an error with its details" do
          expect(Karafka.monitor).to have_received(:instrument).with(
            "error.occurred",
            caller: client,
            error: error,
            type: "connection.client.poll.error"
          ).once
        end
      end

      context "when the error has no offset in its details" do
        let(:error) { Rdkafka::RdkafkaError.new(-199) }

        it "expect not to report it" do
          expect(Karafka.monitor).not_to have_received(:instrument).with("error.occurred", any_args)
        end
      end
    end

    context "when a fatal error is raised" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL, fatal: true) }

      before do
        # Long enough for a retry
        allow(subscription_group).to receive(:max_wait_time).and_return(1_000)
        allow(kafka).to receive(:poll).and_invoke(->(_) { raise error }, ->(_) {})
      end

      it "expect to raise it without retrying" do
        expect { client.batch_poll }.to raise_error(error)
        expect(kafka).to have_received(:poll).once
      end

      it "expect to report it as an error" do
        expect { client.batch_poll }.to raise_error(error)

        expect(Karafka.monitor).to have_received(:instrument).with(
          "error.occurred",
          caller: client,
          error: error,
          type: "connection.client.poll.error"
        ).once
      end
    end

    context "when the same error is not fatal" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before do
        # Long enough for a retry
        allow(subscription_group).to receive(:max_wait_time).and_return(1_000)
        allow(kafka).to receive(:poll).and_invoke(->(_) { raise error }, ->(_) {})
      end

      it "expect to retry the poll" do
        client.batch_poll
        expect(kafka).to have_received(:poll).at_least(:twice)
      end
    end

    context "when draining prefetched messages" do
      let(:kafka) { instance_double(Rdkafka::Consumer, events_poll: nil) }
      let(:topic_name) { SecureRandom.hex(6) }
      let(:max_messages) { 100 }
      let(:first) { build(:kafka_fetched_message, topic: topic_name, partition: 0, offset: 0) }
      let(:drained) { [] }

      let(:revocation) do
        {
          subscription_group_id: subscription_group.id,
          tpl: Rdkafka::Consumer::TopicPartitionList.new(
            topic_name => [Rdkafka::Consumer::Partition.new(0, nil)]
          )
        }
      end

      let(:buffer_state) do
        state = {}
        client.batch_poll.each do |topic, partition, messages, eof|
          state[[topic, partition]] = { offsets: messages.map(&:offset), eof: eof }
        end
        state
      end

      def message(partition, offset, topic = topic_name)
        build(:kafka_fetched_message, topic: topic, partition: partition, offset: offset)
      end

      # Holds the drain seek to the given offset and seeks partition 0 to 7 from another thread
      # meanwhile. Returns the seek offsets made while it was held and all of them
      def seek_offsets_with_drain_seek_held(drain_offset)
        release = Queue.new
        entered = Queue.new
        offsets = []

        allow(kafka).to receive(:seek) do |seek|
          offsets << seek.offset
          next unless seek.offset == drain_offset

          entered << true
          release.pop
        end

        poller = Thread.new { client.batch_poll }
        entered.pop
        other = Thread.new { client.seek(Karafka::Messages::Seek.new(topic_name, 0, 7)) }
        Thread.pass until other.status == "sleep" || !other.alive?
        held = offsets.dup
        release << true
        [poller, other].each(&:join)

        [held, offsets]
      end

      def eof_error(partition, offset)
        Rdkafka::RdkafkaError.new(
          -191,
          details: { topic: topic_name, partition: partition, offset: offset }
        )
      end

      before do
        allow(client).to receive(:kafka).and_return(kafka)
        allow(subscription_group).to receive_messages(max_wait_time: 1_000, max_messages: max_messages)
        allow(kafka).to receive(:poll).and_return(first, nil)
        allow(kafka).to receive(:poll_batch_nb).and_return(drained)
        allow(Karafka.monitor).to receive(:instrument).and_call_original
      end

      context "when only messages are ready" do
        let(:drained) { [message(0, 1), message(0, 2)] }

        it "expect to drain them into the buffer after the first message" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1, 2], eof: false })
        end

        it "expect to drain without waiting and only as much as there is room for" do
          client.batch_poll
          expect(kafka).to have_received(:poll_batch_nb).with(0, max_items: 99)
        end
      end

      context "when batch polling is off" do
        let(:drained) { [message(0, 1), message(0, 2)] }

        let(:original_batch_polling) { Karafka::App.config.internal.connection.batch_polling }

        let(:client_without_batch_polling) { described_class.new(subscription_group, -> { true }) }

        before do
          original_batch_polling
          Karafka::App.config.internal.connection.batch_polling = false
          allow(client_without_batch_polling).to receive(:kafka).and_return(kafka)
        end

        after { Karafka::App.config.internal.connection.batch_polling = original_batch_polling }

        it "expect not to drain" do
          client_without_batch_polling.batch_poll
          expect(kafka).not_to have_received(:poll_batch_nb)
        end

        it "expect to poll messages one by one" do
          offsets = []
          client_without_batch_polling.batch_poll.each { |_, _, messages| offsets << messages.map(&:offset) }
          expect(offsets).to eq([[0]])
        end
      end

      context "when the first message fills the buffer" do
        let(:max_messages) { 1 }

        it "expect not to drain" do
          client.batch_poll
          expect(kafka).not_to have_received(:poll_batch_nb)
        end
      end

      context "when nothing was polled" do
        before { allow(kafka).to receive(:poll).and_return(nil) }

        it "expect not to drain" do
          client.batch_poll
          expect(kafka).not_to have_received(:poll_batch_nb)
        end
      end

      context "when partition eof is in the middle of the drain" do
        let(:drained) { [message(0, 1), eof_error(0, 2), message(1, 0)] }

        it "expect to keep all the messages and mark the eof" do
          expect(buffer_state).to eq(
            [topic_name, 0] => { offsets: [0, 1], eof: true },
            [topic_name, 1] => { offsets: [0], eof: false }
          )
        end

        it "expect to finish the batch after the drain" do
          client.batch_poll
          expect(kafka).to have_received(:poll).once
        end
      end

      context "when a message of the same partition comes after its eof" do
        let(:drained) { [eof_error(0, 1), message(0, 1)] }

        it "expect not to mark the partition as eof" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1], eof: false })
        end

        it "expect to continue polling" do
          client.batch_poll
          expect(kafka).to have_received(:poll).twice
        end
      end

      context "when a later partition stays at eof after the first one is cleared" do
        let(:drained) { [eof_error(0, 1), eof_error(1, 1), message(0, 1)] }

        it "expect to finish the batch after the drain" do
          client.batch_poll
          expect(kafka).to have_received(:poll).once
        end
      end

      context "when messages are already in the buffer before the eof poll" do
        before do
          allow(kafka).to receive(:poll).and_invoke(->(_) { first }, ->(_) { raise eof_error(0, 1) })
          allow(kafka).to receive(:poll_batch_nb).and_return([], [eof_error(1, 0)])
        end

        it "expect to drain only as much as there is room for after the eof" do
          client.batch_poll
          expect(kafka).to have_received(:poll_batch_nb).with(0, max_items: 99).twice
        end
      end

      context "when the blocking poll returns an eof" do
        let(:drained) { [eof_error(1, 0), message(2, 0), eof_error(2, 1)] }

        before { allow(kafka).to receive(:poll).and_raise(eof_error(0, 0)) }

        it "expect to drain the eof events of other partitions into the same batch" do
          expect(buffer_state).to eq(
            [topic_name, 0] => { offsets: [], eof: true },
            [topic_name, 1] => { offsets: [], eof: true },
            [topic_name, 2] => { offsets: [0], eof: true }
          )
        end

        it "expect to drain without waiting and to finish the batch after the drain" do
          client.batch_poll
          expect(kafka).to have_received(:poll_batch_nb).with(0, max_items: 100)
          expect(kafka).to have_received(:poll).once
        end

        context "when the assignment changed during that poll" do
          let(:assignment) do
            {
              subscription_group_id: subscription_group.id,
              tpl: Rdkafka::Consumer::TopicPartitionList.new(
                topic_name => [Rdkafka::Consumer::Partition.new(0, nil)]
              )
            }
          end

          before do
            allow(kafka).to receive(:poll) do
              client.rebalance_manager.on_rebalance_partitions_assigned(assignment)
              raise eof_error(0, 0)
            end
          end

          it "expect not to drain" do
            client.batch_poll
            expect(kafka).not_to have_received(:poll_batch_nb)
          end
        end
      end

      context "when many partitions reach eof in one drain" do
        let(:drained) { [message(1, 0), eof_error(0, 1), eof_error(1, 1)] }

        it "expect to mark all of them" do
          expect(buffer_state).to eq(
            [topic_name, 0] => { offsets: [0], eof: true },
            [topic_name, 1] => { offsets: [0], eof: true }
          )
        end
      end

      context "when there is no eof in the drain" do
        let(:drained) { [message(0, 1)] }

        it "expect to continue polling" do
          client.batch_poll
          expect(kafka).to have_received(:poll).twice
        end
      end

      context "when the drain has an unknown topic error and auto creation is on" do
        let(:error) { Rdkafka::RdkafkaError.new(3, details: { topic: topic_name }) }
        let(:drained) { [error, message(0, 1)] }

        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            allow(group).to receive(:kafka)
              .and_return(group.kafka.merge("allow.auto.create.topics": true))
          end
        end

        it "expect to keep the messages after it" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1], eof: false })
        end

        it "expect to instrument the unknown topic event" do
          client.batch_poll

          expect(Karafka.monitor).to have_received(:instrument).with(
            "client.topics.unknown",
            caller: client,
            subscription_group: subscription_group,
            topic: topic_name,
            error: error
          )
        end

        it "expect not to report it as an error" do
          client.batch_poll
          expect(Karafka.monitor).not_to have_received(:instrument).with("error.occurred", any_args)
        end
      end

      context "when the drain has an early reported error" do
        let(:error) { Rdkafka::RdkafkaError.new(-147) }
        let(:drained) { [error, message(0, 1)] }

        it "expect to keep the messages after it" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1], eof: false })
        end

        it "expect to report it as an error" do
          client.batch_poll

          expect(Karafka.monitor).to have_received(:instrument).with(
            "error.occurred",
            caller: client,
            error: error,
            type: "connection.client.poll.error"
          )
        end
      end

      context "when the drain has a retryable error that is not early reported" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT) }
        let(:drained) { [error, message(0, 1)] }

        it "expect to keep the messages after it" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1], eof: false })
        end

        it "expect not to report it as on the first attempt of a blocking poll" do
          client.batch_poll
          expect(Karafka.monitor).not_to have_received(:instrument).with("error.occurred", any_args)
        end

        context "when the time tracker does not allow a retry" do
          before do
            allow(Karafka::TimeTrackers::Poll).to receive(:new).and_wrap_original do |original, *args|
              original.call(*args).tap do |tracker|
                allow(tracker).to receive(:retryable?).and_return(false)
              end
            end
          end

          it "expect to raise it" do
            expect { client.batch_poll }.to raise_error(error)
          end

          it "expect to report it as an error" do
            expect { client.batch_poll }.to raise_error(error)

            expect(Karafka.monitor).to have_received(:instrument).with(
              "error.occurred",
              caller: client,
              error: error,
              type: "connection.client.poll.error"
            )
          end
        end
      end

      context "when the drain has many errors and eofs" do
        let(:timed_out) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT) }

        def trackers_built_with(drained)
          built = 0

          allow(kafka).to receive(:poll).and_return(first, nil)
          allow(kafka).to receive(:poll_batch_nb).and_return(drained)
          allow(Karafka::TimeTrackers::Poll).to receive(:new).and_wrap_original do |original, *args|
            built += 1
            original.call(*args)
          end

          client.batch_poll

          built
        end

        it "expect to check the time left once per drain, not per error" do
          baseline = trackers_built_with([message(0, 1)])
          errors = trackers_built_with([timed_out, eof_error(1, 0), timed_out, message(1, 1)])

          expect(errors).to eq(baseline + 1)
        end

        it "expect not to check the time left for eofs" do
          baseline = trackers_built_with([message(0, 1)])
          eofs = trackers_built_with([eof_error(1, 0), eof_error(2, 0), message(1, 1), message(2, 1)])

          expect(eofs).to eq(baseline)
        end
      end

      [-199, -155].each do |code|
        context "when the drain has a message that failed to build with #{code}" do
          let(:error) do
            Rdkafka::RdkafkaError.new(code, details: { topic: topic_name, partition: 0, offset: 2 })
          end

          let(:drained) { [message(0, 1), error, message(0, 3)] }

          it "expect to keep the messages around it" do
            expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1, 3], eof: false })
          end

          it "expect to report it" do
            client.batch_poll

            expect(Karafka.monitor).to have_received(:instrument).with(
              "error.occurred",
              caller: client,
              error: error,
              type: "connection.client.poll.error"
            )
          end

          context "when the batch has no time left for a retry" do
            before { allow(subscription_group).to receive(:max_wait_time).and_return(100) }

            it "expect to keep the messages around it as a blocking poll would retry it" do
              expect(buffer_state).to eq([topic_name, 0] => { offsets: [0, 1, 3], eof: false })
            end
          end
        end
      end

      context "when a partition is revoked and assigned back inside of the drain" do
        let(:drained) { [message(0, 1), message(0, 2), message(1, 0)] }

        let(:tpl) do
          {
            subscription_group_id: subscription_group.id,
            tpl: Rdkafka::Consumer::TopicPartitionList.new(
              topic_name => [Rdkafka::Consumer::Partition.new(0, nil)]
            )
          }
        end

        let(:position) { 3 }

        before do
          allow(kafka).to receive(:seek)
          allow(kafka).to receive(:position) do
            Rdkafka::Consumer::TopicPartitionList.new(
              topic_name => [Rdkafka::Consumer::Partition.new(0, position)]
            )
          end
          allow(kafka).to receive(:poll_batch_nb) do
            client.rebalance_manager.on_rebalance_partitions_revoked(tpl)
            client.rebalance_manager.on_rebalance_partitions_assigned(tpl)
            drained
          end
        end

        it "expect to remove its drained messages" do
          expect(buffer_state).to eq([topic_name, 1] => { offsets: [0], eof: false })
        end

        it "expect to seek it back to the first of them" do
          client.batch_poll

          expect(kafka).to have_received(:seek) do |seek|
            expect([seek.topic, seek.partition, seek.offset]).to eq([topic_name, 0, 1])
          end
        end

        context "when another thread seeks while the drain seeks it back" do
          it "expect the other seek to wait for it" do
            expect(seek_offsets_with_drain_seek_held(1)).to eq([[1], [1, 7]])
          end
        end

        context "when the partition is sought between the drain call and its seek back" do
          before do
            allow(kafka).to receive(:poll_batch_nb) do
              client.rebalance_manager.on_rebalance_partitions_revoked(tpl)
              client.rebalance_manager.on_rebalance_partitions_assigned(tpl)
              client.seek(Karafka::Messages::Seek.new(topic_name, 0, 7))
              drained
            end
          end

          it "expect not to overwrite that seek" do
            client.batch_poll

            expect(kafka).to have_received(:seek).once
            expect(kafka).to have_received(:seek).with(have_attributes(offset: 7))
          end
        end

        context "when the partition is only assigned inside of the drain" do
          before do
            allow(kafka).to receive(:poll_batch_nb) do
              client.rebalance_manager.on_rebalance_partitions_assigned(tpl)
              drained
            end
          end

          it "expect to keep its drained messages and not to seek it" do
            expect(buffer_state).to eq(
              [topic_name, 0] => { offsets: [0, 1, 2], eof: false },
              [topic_name, 1] => { offsets: [0], eof: false }
            )
            expect(kafka).not_to have_received(:seek)
          end
        end

        context "when only a message from before the revocation was drained" do
          let(:first) { message(0, 5) }
          let(:drained) { [message(0, 6)] }
          let(:position) { 5 }

          it "expect not to seek forward past the restart point" do
            client.batch_poll
            expect(kafka).not_to have_received(:seek)
          end
        end
      end

      context "when the drain goes back in offsets without a seek" do
        let(:first) { message(0, 300) }
        let(:drained) { [message(0, 0), message(0, 1)] }
        let(:position) { 301 }

        before do
          allow(kafka).to receive(:seek)
          allow(kafka).to receive(:position) do
            Rdkafka::Consumer::TopicPartitionList.new(
              topic_name => [Rdkafka::Consumer::Partition.new(0, position)]
            )
          end
        end

        it "expect to seek the stale position to right after the last drained message" do
          client.batch_poll

          expect(kafka).to have_received(:seek) do |seek|
            expect([seek.topic, seek.partition, seek.offset]).to eq([topic_name, 0, 2])
          end
        end

        context "when the position is already right after the last drained message" do
          let(:position) { 2 }

          it "expect not to seek" do
            client.batch_poll
            expect(kafka).not_to have_received(:seek)
          end
        end

        context "when the partition was revoked in an earlier batch" do
          let(:first) { message(1, 0) }

          before do
            batches = [[], drained]

            allow(kafka).to receive(:poll).and_return(message(0, 300), first, nil)
            allow(kafka).to receive(:poll_batch_nb) do
              batch = batches.shift
              client.rebalance_manager.on_rebalance_partitions_revoked(revocation) if batch.empty?
              batch
            end
          end

          it "expect not to compare its drained messages with offsets from before" do
            client.batch_poll
            client.batch_poll

            expect(kafka).not_to have_received(:position)
          end
        end

        context "when another thread seeks while the drain aligns the position" do
          it "expect the other seek to wait for it" do
            expect(seek_offsets_with_drain_seek_held(2)).to eq([[2], [2, 7]])
          end
        end

        context "when the partition is sought between the drain call and its seek" do
          before do
            allow(kafka).to receive(:poll_batch_nb) do
              client.seek(Karafka::Messages::Seek.new(topic_name, 0, 7))
              drained
            end
          end

          it "expect not to overwrite that seek" do
            client.batch_poll

            expect(kafka).to have_received(:seek).once
            expect(kafka).to have_received(:seek).with(have_attributes(offset: 7))
          end
        end

        context "when another partition is sought between the drain call and its seek" do
          before do
            allow(kafka).to receive(:poll_batch_nb) do
              client.seek(Karafka::Messages::Seek.new(topic_name, 1, 7))
              drained
            end
          end

          it "expect to seek the stale position" do
            client.batch_poll

            expect(kafka).to have_received(:seek).with(have_attributes(partition: 0, offset: 2))
          end
        end

        context "when the partition is paused with an offset between the drain call and its seek" do
          before do
            allow(client).to receive(:internal_commit_offsets)
            allow(kafka).to receive_messages(
              pause: nil,
              assignment: { topic_name => [Rdkafka::Consumer::Partition.new(0, nil)] }
            )
            allow(kafka).to receive(:poll_batch_nb) do
              client.pause(topic_name, 0, 7)
              drained
            end
          end

          it "expect not to overwrite the seek of that pause" do
            client.batch_poll

            expect(kafka).to have_received(:seek).once
            expect(kafka).to have_received(:seek).with(have_attributes(offset: 7))
          end
        end

        context "when the partition is paused without an offset between the drain call and its seek" do
          before do
            allow(client).to receive(:internal_commit_offsets)
            allow(kafka).to receive_messages(
              pause: nil,
              assignment: { topic_name => [Rdkafka::Consumer::Partition.new(0, nil)] }
            )
            allow(kafka).to receive(:poll_batch_nb) do
              client.pause(topic_name, 0)
              drained
            end
          end

          it "expect to seek the stale position" do
            client.batch_poll

            expect(kafka).to have_received(:seek).with(have_attributes(partition: 0, offset: 2))
          end
        end

        context "when the partition was sought before the drain call" do
          before { client.seek(Karafka::Messages::Seek.new(topic_name, 0, 7)) }

          it "expect to seek the stale position" do
            client.batch_poll

            expect(kafka).to have_received(:seek).with(have_attributes(partition: 0, offset: 2))
          end
        end

        context "when the rewound partition is revoked inside of the drain" do
          let(:first) { message(0, 300) }
          let(:drained) { [message(0, 0)] }

          before do
            allow(kafka).to receive(:poll_batch_nb) do
              client.rebalance_manager.on_rebalance_partitions_revoked(revocation)
              drained
            end
          end

          it "expect not to seek it" do
            client.batch_poll
            expect(kafka).not_to have_received(:seek)
          end
        end

        context "when only the blocking poll goes back in offsets" do
          before do
            allow(kafka).to receive(:poll).and_return(message(0, 300), nil, message(0, 0), nil)
            allow(kafka).to receive(:poll_batch_nb).and_return([], [message(1, 0)])
          end

          it "expect not to check the position" do
            client.batch_poll
            client.batch_poll

            expect(kafka).not_to have_received(:position)
          end
        end

        context "when the drain goes forward" do
          let(:first) { message(0, 0) }

          it "expect not to check the position" do
            client.batch_poll
            expect(kafka).not_to have_received(:position)
          end
        end
      end

      context "when the drain has an error that cannot be retried" do
        let(:error) { Rdkafka::RdkafkaError.new(3, details: { topic: topic_name }) }
        let(:drained) { [message(0, 1), error] }

        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            allow(group).to receive(:kafka)
              .and_return(group.kafka.merge("allow.auto.create.topics": false))
          end
        end

        before { allow(Karafka::App).to receive(:running?).and_return(false) }

        it "expect to raise it" do
          expect { client.batch_poll }.to raise_error(error)
        end

        it "expect to report it as an error" do
          expect { client.batch_poll }.to raise_error(error)

          expect(Karafka.monitor).to have_received(:instrument).with(
            "error.occurred",
            caller: client,
            error: error,
            type: "connection.client.poll.error"
          )
        end
      end

      context "when the drain error action is not supported" do
        let(:drained) do
          [message(0, 1), Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT)]
        end

        let(:classifier_class) { Karafka::Connection::ConsumerGroups::PollErrorClassifier }
        let(:decision) { classifier_class::Decision.new(action: :unsupported, report: false) }

        subject(:client) do
          allow(classifier_class)
            .to receive(:new)
            .and_return(instance_double(classifier_class, call: decision))

          described_class.new(subscription_group, -> { true })
        end

        it "expect to raise the unsupported case error" do
          expect { client.batch_poll }.to raise_error(Karafka::Errors::UnsupportedCaseError)
        end
      end

      context "when partitions are revoked inside of the drain" do
        let(:drained) { [message(0, 1), message(1, 0), message(1, 0)] }

        before do
          allow(kafka).to receive(:poll_batch_nb) do
            client.rebalance_manager.on_rebalance_partitions_revoked(revocation)
            drained
          end
        end

        it "expect to remove the drained messages of the revoked partitions and duplicates" do
          expect(buffer_state).to eq([topic_name, 1] => { offsets: [0], eof: false })
        end
      end

      context "when partitions were revoked and assigned back during the first poll" do
        let(:drained) { [message(0, 1)] }

        let(:assignment) do
          {
            subscription_group_id: subscription_group.id,
            tpl: Rdkafka::Consumer::TopicPartitionList.new(
              topic_name => [Rdkafka::Consumer::Partition.new(0, nil)]
            )
          }
        end

        before do
          allow(kafka).to receive(:poll) do
            client.rebalance_manager.on_rebalance_partitions_revoked(assignment)
            client.rebalance_manager.on_rebalance_partitions_assigned(assignment)
            first
          end
        end

        it "expect to keep the message of the new assignment and not to drain" do
          expect(buffer_state).to eq([topic_name, 0] => { offsets: [0], eof: false })
          expect(kafka).not_to have_received(:poll_batch_nb)
        end
      end
    end

    context "when partitions get assigned" do
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(topic_name, [0, 1]) }
      end

      let(:messages) do
        Array.new(3) do |index|
          build(:kafka_fetched_message, topic: topic_name, partition: index % 2, offset: index + 5)
        end
      end

      let(:assign_and_return) do
        lambda do |result|
          client.rebalance_manager.on_rebalance_partitions_assigned(
            subscription_group_id: subscription_group.id,
            tpl: tpl
          )

          result
        end
      end

      let(:batch_sizes) { Array.new(3) { client.batch_poll.size } }

      before do
        allow(subscription_group).to receive(:max_wait_time).and_return(1_000)
        allow(kafka).to receive(:poll_batch_nb).and_return([])
      end

      context "when the batch with the assignment ended without messages" do
        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(nil) },
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) { messages[2] },
            ->(_) {}
          )
        end

        it "expect to end only the next batch on its first message" do
          expect(batch_sizes).to eq([0, 1, 2])
        end
      end

      context "when the batch with the assignment ended without messages and more are prefetched" do
        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(nil) },
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) {}
          )

          allow(kafka).to receive(:poll_batch_nb).and_return([messages[2]])
        end

        it "expect to end the next batch on its first message without draining" do
          expect(batch_sizes).to eq([0, 1, 2])
          expect(kafka).to have_received(:poll_batch_nb).once
        end
      end

      context "when the batch with the assignment ended without messages and the next gets an eof" do
        let(:eof) do
          Rdkafka::RdkafkaError.new(-191, details: { topic: topic_name, partition: 0, offset: 5 })
        end

        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(nil) },
            ->(_) { raise eof }
          )

          allow(kafka).to receive(:poll_batch_nb).and_return([messages[1]])
        end

        it "expect not to drain after the eof" do
          expect(Array.new(2) { client.batch_poll.size }).to eq([0, 0])
          expect(kafka).not_to have_received(:poll_batch_nb)
        end
      end

      context "when a drain revokes the partitions of its batch and gets an assignment" do
        let(:revoked_tpl) do
          Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(topic_name, [2]) }
        end

        let(:revoked_message) do
          build(:kafka_fetched_message, topic: topic_name, partition: 2, offset: 0)
        end

        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { revoked_message },
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) {}
          )

          allow(kafka).to receive(:poll_batch_nb).and_invoke(
            lambda do |*|
              client.rebalance_manager.on_rebalance_partitions_revoked(
                subscription_group_id: subscription_group.id,
                tpl: revoked_tpl
              )

              assign_and_return.call([])
            end,
            ->(*) { [] }
          )
        end

        it "expect to end the next batch on its first message" do
          expect(batch_sizes).to eq([0, 1, 1])
        end
      end

      context "when the next batch gets no message within the first tick" do
        let(:original_tick_interval) { Karafka::App.config.internal.tick_interval }

        before do
          original_tick_interval
          Karafka::App.config.internal.tick_interval = 10

          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(nil) },
            lambda do |_|
              sleep(0.02)

              nil
            end,
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) { messages[2] },
            ->(_) {}
          )
        end

        after { Karafka::App.config.internal.tick_interval = original_tick_interval }

        it "expect to end it on its first message, not on the tick" do
          expect(batch_sizes).to eq([0, 1, 2])
        end
      end

      context "when the batch with the assignment got a message" do
        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(messages[0]) },
            ->(_) { messages[1] },
            ->(_) { messages[2] },
            ->(_) {}
          )
        end

        it "expect not to end the next batch on its first message" do
          expect(batch_sizes).to eq([1, 2, 0])
        end
      end

      context "when the batch ended without messages on a revocation only" do
        before do
          allow(kafka).to receive(:poll).and_invoke(
            lambda do |_|
              client.rebalance_manager.on_rebalance_partitions_revoked(
                subscription_group_id: subscription_group.id,
                tpl: tpl
              )

              nil
            end,
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) {}
          )
        end

        it "expect not to end the next batch on its first message" do
          expect(batch_sizes).to eq([0, 2, 0])
        end
      end

      context "when the client is reset after the batch with the assignment ended without messages" do
        before do
          allow(kafka).to receive(:poll).and_invoke(
            ->(_) { assign_and_return.call(nil) },
            ->(_) { messages[0] },
            ->(_) { messages[1] },
            ->(_) { messages[2] },
            ->(_) {}
          )
        end

        it "expect not to end the first batch after the reset on its first message" do
          expect(client.batch_poll.size).to eq(0)

          client.reset

          expect(client.batch_poll.size).to eq(3)
        end
      end
    end
  end

  describe "#reset" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }
    let(:sg_id) { subscription_group.id }
    let(:error_callbacks) do
      Karafka::Core::Instrumentation.error_callbacks.instance_variable_get(:@callbacks)
    end

    before do
      client.instance_variable_set(:@kafka, kafka)
      Karafka::Core::Instrumentation.statistics_callbacks.add(sg_id, -> {})
      Karafka::Core::Instrumentation.error_callbacks.add(sg_id, -> {})
      Karafka::Core::Instrumentation.oauthbearer_token_refresh_callbacks.add(sg_id, -> {})
    end

    after do
      Karafka::Core::Instrumentation.statistics_callbacks.delete(sg_id)
      Karafka::Core::Instrumentation.error_callbacks.delete(sg_id)
      Karafka::Core::Instrumentation.oauthbearer_token_refresh_callbacks.delete(sg_id)
    end

    context "when closing the kafka consumer" do
      let(:registered_on_close) { [] }

      before do
        allow(kafka).to receive(:close) { registered_on_close << error_callbacks.key?(sg_id) }
      end

      it "expect to keep the error callback until the consumer is closed" do
        client.reset

        expect(registered_on_close).to eq([true])
      end

      it "expect to remove the error callback after the close" do
        client.reset

        expect(error_callbacks).not_to have_key(sg_id)
      end
    end

    context "when closing the kafka consumer raises" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before { allow(kafka).to receive(:close).and_raise(error) }

      it "expect to remove the error callback anyhow" do
        expect { client.reset }.to raise_error(Rdkafka::RdkafkaError)
        expect(error_callbacks).not_to have_key(sg_id)
      end
    end
  end

  describe "#stop after #reset" do
    let(:kafka) { instance_double(Rdkafka::Consumer) }
    let(:assigned) { instance_double(Rdkafka::Consumer::TopicPartitionList, empty?: false) }
    let(:unassigned) { instance_double(Rdkafka::Consumer::TopicPartitionList, empty?: true) }

    before do
      allow(client).to receive(:build_consumer).and_return(kafka)
      allow(kafka).to receive_messages(
        start: nil, unsubscribe: nil, close: nil, member_id: "", events_poll: nil
      )
      allow(kafka).to receive(:assignment).and_return(assigned, unassigned, assigned, unassigned)

      client.events_poll
      client.stop
      client.reset
    end

    context "when the client was used again after the reset" do
      it "expect to unsubscribe again on a stop" do
        client.events_poll
        client.stop

        expect(kafka).to have_received(:unsubscribe).twice
        expect(kafka).to have_received(:close).twice
      end
    end

    context "when the client was not used after the reset" do
      it "expect not to build a new consumer only to stop it" do
        client.stop

        expect(client).to have_received(:build_consumer).once
        expect(kafka).to have_received(:unsubscribe).once
        expect(kafka).to have_received(:close).once
      end
    end
  end

  describe "#stop without a consumer" do
    before do
      allow(client).to receive(:build_consumer)

      client.stop
    end

    it "expect not to build a consumer" do
      expect(client).not_to have_received(:build_consumer)
    end
  end

  describe "#inspect" do
    let(:client_name) { "test-consumer-1" }

    before do
      allow(client).to receive(:name).and_return(client_name)
    end

    context "when client is open" do
      it "expect to show client details with open state" do
        result = client.inspect

        expect(result).to include(described_class.name)
        expect(result).to include("state=open")
      end
    end

    context "when client is closed" do
      before { client.instance_variable_set(:@closed, true) }

      it "expect to show client details with closed state" do
        result = client.inspect

        expect(result).to include("state=closed")
      end
    end

    context "when name is empty" do
      before { allow(client).to receive(:name).and_return("") }

      it "expect to handle empty name gracefully" do
        result = client.inspect

        expect(result).to include('name=""')
      end
    end

    it "expect to not call inspect on complex nested objects" do
      allow(client.instance_variable_get(:@subscription_group)).to receive(:inspect)
      allow(client.instance_variable_get(:@buffer)).to receive(:inspect)
      allow(client.instance_variable_get(:@rebalance_manager)).to receive(:inspect)

      client.inspect

      expect(client.instance_variable_get(:@subscription_group)).not_to have_received(:inspect)
      expect(client.instance_variable_get(:@buffer)).not_to have_received(:inspect)
      expect(client.instance_variable_get(:@rebalance_manager)).not_to have_received(:inspect)
    end

    it "expect to be safe for logging without performance issues" do
      start_time = Time.now
      client.inspect
      end_time = Time.now

      expect(end_time - start_time).to be < 0.01
    end
  end
end
