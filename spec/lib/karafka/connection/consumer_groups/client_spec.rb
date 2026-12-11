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

      before { allow(subscription_group).to receive(:max_wait_time).and_return(1_000) }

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
