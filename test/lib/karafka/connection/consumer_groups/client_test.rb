# frozen_string_literal: true

describe_current do
  let(:client) { described_class.new(subscription_group, -> { true }) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  describe "rebalance events handling" do
    let(:listeners) { [] }
    let(:other_client) do
      described_class.new(build(:routing_subscription_group), -> { true })
    end
    let(:tpl) do
      Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic("topic_name", [1]) }
    end

    before do
      Rdkafka::Config.any_instance.stubs(:consumer_rebalance_listener=).with do |listener|
        listeners << listener
      end

      client.events_poll
      other_client
    end

    after do
      client.stop
      other_client.stop
    end

    describe "#on_partitions_assigned" do
      before { listeners.first.on_partitions_assigned(tpl) }

      it "expect to track the change on this client" do
        assert_equal({ "topic_name" => [1] }, client.rebalance_manager.assigned_partitions)
      end

      it "expect not to track it on another client manager" do
        assert_empty other_client.rebalance_manager.assigned_partitions
      end
    end

    describe "#on_partitions_revoked" do
      before { listeners.first.on_partitions_revoked(tpl) }

      it "expect to track the change on this client" do
        assert_equal({ "topic_name" => [1] }, client.rebalance_manager.revoked_partitions)
      end

      it "expect not to track it on another client manager" do
        assert_empty other_client.rebalance_manager.revoked_partitions
      end
    end

    describe "on a client reset" do
      before do
        client.reset
        client.events_poll
      end

      it "expect to hand the same rebalance listener to the rebuilt consumer" do
        assert_equal 2, listeners.size
        assert_equal 1, listeners.uniq.size
      end
    end
  end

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
    # test
    it "expect to give it proper names within the lifecycle" do
      assert_equal "#{Karafka::App.config.client_id}#consumer-#{start_nr}", client.name

      client.reset
      client.send(:kafka)

      assert_equal "#{Karafka::App.config.client_id}#consumer-#{start_nr + 1}", client.name

      client.stop
      client.send(:kafka)

      assert_equal "#{Karafka::App.config.client_id}#consumer-#{start_nr + 2}", client.name
    end
  end

  describe "#stop" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
    let(:full) do
      stub(empty?: false).responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
    end
    let(:none) do
      stub(empty?: true).responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
    end

    before do
      client.stubs(:build_consumer).returns(kafka)
      kafka.stubs(start: nil, name: "test-consumer", unsubscribe: nil, events_poll: nil)
      kafka.stubs(:close).with { |*args| calls[:close] << args }
      kafka.stubs(:assignment).returns(full, none)
      client.stubs(:ping).with { |*args| calls[:ping] << args }
      client.stubs(:sleep)

      client.events_poll
    end

    context "when the member id is cleared only after the assignment is empty" do
      before { kafka.stubs(:member_id).returns("member-1", "member-1", "") }

      it "expect to keep pinging until the member id is cleared and only then close" do
        client.stop

        assert_equal 2, calls[:ping].size
        assert_equal 1, calls[:close].size
      end
    end

    context "when the KIP-848 consumer protocol is used" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          config = sub_group.kafka.merge("group.protocol": "consumer")
          sub_group.stubs(:kafka).returns(config)
        end
      end

      before do
        kafka
          .stubs(:member_id)
          .with { |*args| calls[:member_id] << args }
          .returns("client-generated-id")
      end

      it "expect not to wait for the member id that this protocol keeps after the leave" do
        client.stop

        assert_empty calls[:member_id]
        assert_empty calls[:ping]
        assert_equal 1, calls[:close].size
      end
    end

    context "when the member id is never cleared" do
      before do
        kafka.stubs(:member_id).returns("member-1")
        client.stubs(:shutdown_timeout).returns(0)
      end

      it "expect to still close within the unsubscribe time cap" do
        client.stop

        assert_equal 1, calls[:close].size
      end
    end
  end

  describe "#assignment" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }

    before do
      client.stubs(:kafka).returns(kafka)
      kafka.expects(:assignment)
    end

    it "expect to delegate to client" do
      client.assignment
    end
  end

  describe "#assignment_lost?" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }

    before do
      client.stubs(:kafka).returns(kafka)
      kafka.expects(:assignment_lost?)
    end

    it "expect to delegate to client" do
      client.assignment_lost?
    end
  end

  describe "#cooperatively_assigned?" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
    let(:lost) { false }
    let(:eager) { false }
    let(:tpl) do
      Rdkafka::Consumer::TopicPartitionList.new.tap do |list|
        list.add_topic("topic_name", [1, 3])
      end
    end

    before do
      subscription_group.stubs(:eager_rebalance?).returns(eager)
      client.stubs(:kafka).returns(kafka)
      kafka.stubs(:assignment).returns(tpl)
      kafka.stubs(:assignment_lost?).returns(lost)
    end

    it "expect to find only the assigned topic partitions" do
      assert_same true, client.cooperatively_assigned?("topic_name", 3)
      assert_same false, client.cooperatively_assigned?("topic_name", 2)
      assert_same false, client.cooperatively_assigned?("other_name", 3)
    end

    context "when the consumer group rebalances eagerly" do
      let(:eager) { true }

      it "expect not to be cooperatively assigned" do
        assert_same false, client.cooperatively_assigned?("topic_name", 3)
      end
    end

    context "when the assignment is lost" do
      let(:lost) { true }

      it "expect not to be cooperatively assigned" do
        assert_same false, client.cooperatively_assigned?("topic_name", 3)
      end
    end
  end

  describe "commits rejected with an old generation" do
    let(:kafka) { client.wrapped_kafka.wrapped }
    let(:checks) { [] }
    let(:illegal_generation) { Rdkafka::RdkafkaError.new(22) }

    before do
      client.events_poll

      kafka.stubs(:store_offset)
      kafka.stubs(:assignment_lost?).returns(false)
      kafka.stubs(:commit).raises(illegal_generation)
      client.stubs(:cooperatively_assigned?).with { |*args| checks << args }.returns(false)
    end

    after { client.stop }

    describe "#commit_offsets" do
      it "expect to check the ownership of the given topic partition" do
        assert_same false, client.commit_offsets(async: false, topic: "topic_name", partition: 3)
        assert_equal [["topic_name", 3]], checks
      end

      it "expect not to check the ownership without a topic and partition" do
        assert_same false, client.commit_offsets(async: false)
        assert_empty checks
      end

      it "expect not to check the ownership for an async commit" do
        assert_same false, client.commit_offsets(topic: "topic_name", partition: 3)
        assert_empty checks
      end
    end

    describe "#mark_as_consumed!" do
      let(:marked_message) do
        build(
          :messages_message,
          metadata: build(:messages_metadata, topic: "topic_name", partition: 3)
        )
      end

      it "expect to check the ownership of the message partition" do
        assert_same false, client.mark_as_consumed!(marked_message)
        assert_equal [["topic_name", 3]], checks
      end
    end
  end

  describe "#query_watermark_offsets" do
    let(:topic) { "test_topic" }
    let(:partition) { 0 }
    let(:watermark_offsets) { [100, 200] }
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }

    before do
      client.stubs(:build_consumer).returns(kafka)
      kafka.stubs(
        start: nil,
        name: "test-consumer",
        query_watermark_offsets: watermark_offsets
      )

      client.send(:kafka)
    end

    it "expect to delegate to wrapped kafka" do
      result = client.query_watermark_offsets(topic, partition)

      assert_equal watermark_offsets, result
    end
  end

  describe "#read_partition_offsets" do
    let(:specs) { { "test_topic" => [{ partition: 0, offset: :latest }] } }
    let(:offsets) { [{ topic: "test_topic", partition: 0, offset: 10 }] }
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
    let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsHandle) }
    let(:report) do
      stub(offsets: offsets).responds_like_instance_of(Rdkafka::Admin::ListOffsetsReport)
    end

    before do
      client.stubs(:build_consumer).returns(kafka)
      kafka.stubs(
        start: nil,
        name: "test-consumer",
        list_offsets: handle
      )
      handle.stubs(:wait).returns(report)

      client.send(:kafka)
    end

    it "expect to return the resolved offsets" do
      assert_equal offsets, client.read_partition_offsets(specs)
    end

    context "when the isolation level is not configured" do
      it "expect to resolve them with the librdkafka default of read_committed" do
        kafka
          .expects(:list_offsets)
          .with(specs, isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED)
          .returns(handle)

        client.read_partition_offsets(specs)
      end
    end

    context "when the consumer reads uncommitted" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          config = sub_group.kafka.merge("isolation.level": "read_uncommitted")
          sub_group.stubs(:kafka).returns(config)
        end
      end

      it "expect to resolve them with the read_uncommitted level" do
        kafka
          .expects(:list_offsets)
          .with(specs, isolation_level: Karafka::Admin::IsolationLevels::READ_UNCOMMITTED)
          .returns(handle)

        client.read_partition_offsets(specs)
      end
    end
  end

  describe "#events_poll" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
    let(:no_error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR_NO_ERROR) }

    before do
      client.stubs(:kafka).returns(kafka)
    end

    context "when safe is false and rdkafka raises" do
      before do
        kafka.stubs(:events_poll).raises(no_error)
      end

      it "expect to raise the error" do
        assert_raises(Rdkafka::RdkafkaError) { client.events_poll }
      end
    end

    context "when safe is true and rdkafka raises" do
      before do
        kafka.stubs(:events_poll).raises(no_error)
      end

      it "expect to swallow the error" do
        client.events_poll(safe: true)
      end

      it "expect to return nil" do
        assert_nil client.events_poll(safe: true)
      end
    end

    context "when no error occurs" do
      before do
        kafka.stubs(:events_poll)
      end

      it "expect to instrument the event" do
        Karafka.monitor.expects(:instrument).with(
          "client.events_poll",
          caller: client,
          subscription_group: subscription_group
        )

        client.events_poll
      end
    end
  end

  describe "#batch_poll" do
    let(:kafka) { stub(events_poll: nil).responds_like_instance_of(Rdkafka::Consumer) }
    let(:topic_name) { SecureRandom.hex(6) }
    let(:error) { Rdkafka::RdkafkaError.new(3, details: { topic: topic_name }) }
    let(:polls) { [] }
    let(:events) { Hash.new { |hash, name| hash[name] = [] } }

    before do
      client.stubs(:kafka).returns(kafka)
      subscription_group.stubs(:max_wait_time).returns(100)
      kafka.stubs(:poll).raises(error)

      %w[client.topics.unknown error.occurred].each do |event_id|
        Karafka.monitor.subscribe(event_id) { |event| events[event_id] << event.payload }
      end
    end

    # Mocha stubs return fixed values, while these polls have to run code (a rebalance callback
    # or a sleep) when they are made
    def stub_polls(*steps)
      made_polls = polls

      kafka.define_singleton_method(:poll) do |*args|
        made_polls << args
        step = (steps.size > 1) ? steps.shift : steps.first
        step.call
      end
    end

    [true, "true"].each do |auto_create|
      context "when subscribed topic does not exist and auto creation is #{auto_create.inspect}" do
        # Auto creation is resolved when the client is built, so we stub it before that
        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            config = group.kafka.merge("allow.auto.create.topics": auto_create)
            group.stubs(:kafka).returns(config)
          end
        end

        before do
          client.batch_poll
        end

        it "expect to instrument the unknown topic event" do
          assert_includes(
            events["client.topics.unknown"],
            {
              caller: client,
              subscription_group: subscription_group,
              topic: topic_name,
              error: error
            }
          )
        end

        it "expect not to report it as an error" do
          assert_empty events["error.occurred"]
        end
      end
    end

    [false, "false"].each do |auto_create|
      context "when subscribed topic does not exist and auto creation is #{auto_create.inspect}" do
        # Auto creation is resolved when the client is built, so we stub it before that
        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            config = group.kafka.merge("allow.auto.create.topics": auto_create)
            group.stubs(:kafka).returns(config)
          end
        end

        before do
          # Not running, so the error is not retried
          client.batch_poll
        rescue Rdkafka::RdkafkaError
          nil
        end

        it "expect to raise the error" do
          assert_same error, assert_raises(Rdkafka::RdkafkaError) { client.batch_poll }
        end

        it "expect not to instrument the unknown topic event" do
          assert_empty events["client.topics.unknown"]
        end

        it "expect to report it as an error" do
          assert_includes(
            events["error.occurred"],
            {
              caller: client,
              error: error,
              type: "connection.client.poll.error"
            }
          )
        end
      end
    end

    context "when a retryable error is raised once" do
      let(:reported) do
        { caller: client, error: error, type: "connection.client.poll.error" }
      end

      before do
        # Long enough for a retry
        subscription_group.stubs(:max_wait_time).returns(1_000)
        kafka.stubs(:poll).with { |*args| polls << args }.raises(error).then.returns(nil)

        client.batch_poll
      end

      context "when a message cannot be built and the retry skips it" do
        let(:error) do
          # -199 is bad_msg
          Rdkafka::RdkafkaError.new(-199, details: { topic: topic_name, partition: 0, offset: 2 })
        end

        it "expect to report it as an error with its details" do
          assert_equal 1, events["error.occurred"].count(reported)
        end

        it "expect to retry the poll" do
          assert_operator polls.size, :>=, 2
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
          assert_equal 1, events["error.occurred"].count(reported)
        end
      end

      context "when the error has no offset in its details" do
        let(:error) { Rdkafka::RdkafkaError.new(-199) }

        it "expect not to report it" do
          assert_empty events["error.occurred"]
        end
      end
    end

    context "when a fatal error is raised" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL, fatal: true) }

      before do
        # Long enough for a retry
        subscription_group.stubs(:max_wait_time).returns(1_000)
        kafka.stubs(:poll).with { |*args| polls << args }.raises(error).then.returns(nil)
      end

      it "expect to raise it without retrying" do
        assert_same error, assert_raises(Rdkafka::RdkafkaError) { client.batch_poll }
        assert_equal 1, polls.size
      end

      it "expect to report it as an error" do
        assert_same error, assert_raises(Rdkafka::RdkafkaError) { client.batch_poll }

        assert_equal(
          1,
          events["error.occurred"].count(
            { caller: client, error: error, type: "connection.client.poll.error" }
          )
        )
      end
    end

    context "when the same error is not fatal" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before do
        # Long enough for a retry
        subscription_group.stubs(:max_wait_time).returns(1_000)
        kafka.stubs(:poll).with { |*args| polls << args }.raises(error).then.returns(nil)
      end

      it "expect to retry the poll" do
        client.batch_poll

        assert_operator polls.size, :>=, 2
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
            Karafka::Core::Monitoring::Event.new(
              "rebalance.partitions_assigned",
              subscription_group_id: subscription_group.id,
              tpl: tpl
            )
          )

          result
        end
      end

      let(:batch_sizes) { Array.new(3) { client.batch_poll.size } }

      before { subscription_group.stubs(:max_wait_time).returns(1_000) }

      context "when the batch with the assignment ended without messages" do
        before do
          stub_polls(
            -> { assign_and_return.call(nil) },
            -> { messages[0] },
            -> { messages[1] },
            -> { messages[2] },
            -> {}
          )
        end

        it "expect to end only the next batch on its first message" do
          assert_equal [0, 1, 2], batch_sizes
        end
      end

      context "when the next batch gets no message within the first tick" do
        let(:original_tick_interval) { Karafka::App.config.internal.tick_interval }

        before do
          original_tick_interval
          Karafka::App.config.internal.tick_interval = 10

          stub_polls(
            -> { assign_and_return.call(nil) },
            lambda do
              sleep(0.02)

              nil
            end,
            -> { messages[0] },
            -> { messages[1] },
            -> { messages[2] },
            -> {}
          )
        end

        after { Karafka::App.config.internal.tick_interval = original_tick_interval }

        it "expect to end it on its first message, not on the tick" do
          assert_equal [0, 1, 2], batch_sizes
        end
      end

      context "when the batch with the assignment got a message" do
        before do
          stub_polls(
            -> { assign_and_return.call(messages[0]) },
            -> { messages[1] },
            -> { messages[2] },
            -> {}
          )
        end

        it "expect not to end the next batch on its first message" do
          assert_equal [1, 2, 0], batch_sizes
        end
      end

      context "when the batch ended without messages on a revocation only" do
        before do
          stub_polls(
            lambda do
              client.rebalance_manager.on_rebalance_partitions_revoked(
                Karafka::Core::Monitoring::Event.new(
                  "rebalance.partitions_revoked",
                  subscription_group_id: subscription_group.id,
                  tpl: tpl
                )
              )

              nil
            end,
            -> { messages[0] },
            -> { messages[1] },
            -> {}
          )
        end

        it "expect not to end the next batch on its first message" do
          assert_equal [0, 2, 0], batch_sizes
        end
      end

      context "when the client is reset after the batch with the assignment ended without messages" do
        before do
          stub_polls(
            -> { assign_and_return.call(nil) },
            -> { messages[0] },
            -> { messages[1] },
            -> { messages[2] },
            -> {}
          )
        end

        it "expect not to end the first batch after the reset on its first message" do
          assert_equal 0, client.batch_poll.size

          client.reset

          assert_equal 3, client.batch_poll.size
        end
      end
    end
  end

  describe "#poll" do
    context "when messages are available" do
      let(:polled) { Object.new }
      let(:kafka) { Struct.new(:polled) { def poll(_timeout) = polled }.new(polled) }

      let(:allocated) do
        # Warm up, so one-time allocations are not counted
        10.times { client.send(:poll, 1_000) }

        before = GC.stat(:total_allocated_objects)
        100.times { client.send(:poll, 1_000) }
        GC.stat(:total_allocated_objects) - before
      end

      before do
        skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)

        # Not a Mocha stub, as those allocate on each call
        client.instance_variable_set(:@kafka, kafka)
      end

      it "expect to return the message" do
        assert_same polled, client.send(:poll, 1_000)
      end

      # Ruby 4.1 allocates on an executed `return` in a method with a `rescue`
      it "expect to allocate only the time tracker per message" do
        assert_operator allocated, :<, 150
      end
    end
  end

  describe "#reset" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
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
        kafka.stubs(:close).with { registered_on_close << error_callbacks.key?(sg_id) }
      end

      it "expect to keep the error callback until the consumer is closed" do
        client.reset

        assert_equal [true], registered_on_close
      end

      it "expect to remove the error callback after the close" do
        client.reset

        refute error_callbacks.key?(sg_id)
      end
    end

    context "when closing the kafka consumer raises" do
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before { kafka.stubs(:close).raises(error) }

      it "expect to remove the error callback anyhow" do
        assert_raises(Rdkafka::RdkafkaError) { client.reset }
        refute error_callbacks.key?(sg_id)
      end
    end
  end

  describe "#stop after #reset" do
    let(:kafka) { stub.responds_like_instance_of(Rdkafka::Consumer) }
    let(:assigned) do
      stub(empty?: false).responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
    end
    let(:unassigned) do
      stub(empty?: true).responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
    end

    before do
      client.stubs(:build_consumer).with { |*args| calls[:build_consumer] << args }.returns(kafka)
      kafka.stubs(start: nil, member_id: "", events_poll: nil)
      kafka.stubs(:unsubscribe).with { |*args| calls[:unsubscribe] << args }
      kafka.stubs(:close).with { |*args| calls[:close] << args }
      kafka.stubs(:assignment).returns(assigned, unassigned, assigned, unassigned)

      client.events_poll
      client.stop
      client.reset
    end

    context "when the client was used again after the reset" do
      it "expect to unsubscribe again on a stop" do
        client.events_poll
        client.stop

        assert_equal 2, calls[:unsubscribe].size
        assert_equal 2, calls[:close].size
      end
    end

    context "when the client was not used after the reset" do
      it "expect not to build a new consumer only to stop it" do
        client.stop

        assert_equal 1, calls[:build_consumer].size
        assert_equal 1, calls[:unsubscribe].size
        assert_equal 1, calls[:close].size
      end
    end
  end

  describe "#stop without a consumer" do
    before do
      client.stubs(:build_consumer).with { |*args| calls[:build_consumer] << args }

      client.stop
    end

    it "expect not to build a consumer" do
      assert_empty calls[:build_consumer]
    end
  end

  describe "#inspect" do
    let(:client_name) { "test-consumer-1" }

    before do
      client.stubs(:name).returns(client_name)
    end

    context "when client is open" do
      it "expect to show client details with open state" do
        result = client.inspect

        assert_includes result, described_class.name
        assert_includes result, "state=open"
      end
    end

    context "when client is closed" do
      before { client.instance_variable_set(:@closed, true) }

      it "expect to show client details with closed state" do
        result = client.inspect

        assert_includes result, "state=closed"
      end
    end

    context "when name is empty" do
      before { client.stubs(:name).returns("") }

      it "expect to handle empty name gracefully" do
        result = client.inspect

        assert_includes result, 'name=""'
      end
    end

    it "expect to not call inspect on complex nested objects" do
      %i[@subscription_group @buffer @rebalance_manager].each do |name|
        client.instance_variable_get(name).stubs(:inspect).with { |*args| calls[name] << args }
      end

      client.inspect

      assert_empty calls[:@subscription_group]
      assert_empty calls[:@buffer]
      assert_empty calls[:@rebalance_manager]
    end

    it "expect to be safe for logging without performance issues" do
      start_time = Time.now
      client.inspect
      end_time = Time.now

      assert_operator end_time - start_time, :<, 0.01
    end
  end
end
