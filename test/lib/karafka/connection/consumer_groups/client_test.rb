# frozen_string_literal: true

describe_current do
  let(:client) { described_class.new(subscription_group, -> { true }) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  describe "rebalance events handling" do
    let(:listeners) { [] }
    let(:other_client) { described_class.new(subscription_group, -> { true }) }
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

  describe "monitor subscriptions" do
    let(:rebalance_events) { %w[rebalance.partitions_assigned rebalance.partitions_revoked] }

    it "expect not to subscribe the internal rebalance handlers to the monitor" do
      before = rebalance_events.to_h do |event|
        [event, Karafka.monitor.listeners.fetch(event, []).size]
      end

      described_class.new(subscription_group, -> { true })

      after = rebalance_events.to_h do |event|
        [event, Karafka.monitor.listeners.fetch(event, []).size]
      end

      assert_equal before, after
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
    let(:drains) { [] }
    let(:events) { Hash.new { |hash, name| hash[name] = [] } }
    let(:rebalance_handlers) { [] }

    before do
      Karafka::Instrumentation::Callbacks::ConsumerGroups::Rebalance
        .stubs(:new)
        .with { |_, _, handlers| rebalance_handlers.replace(handlers) }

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
      stub_steps(:poll, polls, steps)
    end

    def stub_drains(*steps)
      stub_steps(:poll_batch_nb, drains, steps)
    end

    # Records the arguments of each call and runs the steps in order, the last one for all later calls
    def stub_steps(name, calls, steps)
      # Ruby warns when a method is redefined
      kafka.singleton_class.remove_method(name) if kafka.singleton_methods(false).include?(name)

      kafka.define_singleton_method(name) do |*args, **options|
        calls << [args, options]
        step = (steps.size > 1) ? steps.shift : steps.first
        step.call
      end
    end

    # Runs the internal handlers as a rebalance callback does while a poll or a drain runs
    def rebalance(type, *partitions)
      event = Karafka::Core::Monitoring::Event.new(
        "rebalance.partitions_#{type}",
        subscription_group_id: subscription_group.id,
        tpl: Rdkafka::Consumer::TopicPartitionList.new.tap do |list|
          list.add_topic(topic_name, partitions)
        end
      )

      rebalance_handlers.each do |handler|
        handler.public_send(:"on_rebalance_partitions_#{type}", event)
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

    context "when draining prefetched messages" do
      let(:max_messages) { 100 }
      let(:first) { fetched(0, 0) }
      let(:drained) { [] }
      let(:position) { 0 }
      let(:seeks) { [] }
      let(:position_checks) { [] }

      let(:reported) do
        { caller: client, error: error, type: "connection.client.poll.error" }
      end

      let(:buffer_state) do
        state = {}
        client.batch_poll.each do |topic, partition, messages, eof|
          state[[topic, partition]] = { offsets: messages.map(&:offset), eof: eof }
        end
        state
      end

      def fetched(partition, offset)
        build(:kafka_fetched_message, topic: topic_name, partition: partition, offset: offset)
      end

      def eof_error(partition, offset)
        Rdkafka::RdkafkaError.new(
          -191,
          details: { topic: topic_name, partition: partition, offset: offset }
        )
      end

      def seek_to(partition, offset)
        client.seek(Karafka::Messages::Seek.new(topic_name, partition, offset))
      end

      # Holds the drain seek to the given offset and seeks partition 0 to 7 from another thread
      # meanwhile. Returns the seek offsets made while it was held and all of them
      def seek_offsets_with_drain_seek_held(drain_offset)
        release = Queue.new
        entered = Queue.new
        offsets = []

        kafka.define_singleton_method(:seek) do |seek|
          offsets << seek.offset
          next unless seek.offset == drain_offset

          entered << true
          release.pop(timeout: 5)
        end

        poller = Thread.new { client.batch_poll }
        entered.pop(timeout: 5)
        other = Thread.new { seek_to(0, 7) }
        Thread.pass until other.status == "sleep" || !other.alive?
        held = offsets.dup
        release << true
        [poller, other].each { |thread| assert thread.join(5) }

        [held, offsets]
      end

      before do
        subscription_group.stubs(max_wait_time: 1_000, max_messages: max_messages)

        stub_polls(-> { first }, -> {})
        stub_drains(-> { drained })

        kafka.stubs(:seek).with { |seek| seeks << [seek.partition, seek.offset] }
        kafka.stubs(:position).with { |*args| position_checks << args }.returns(
          Rdkafka::Consumer::TopicPartitionList.new(
            topic_name => [Rdkafka::Consumer::Partition.new(0, position)]
          )
        )
      end

      context "when only messages are ready" do
        let(:drained) { [fetched(0, 1), fetched(0, 2)] }

        it "expect to drain them into the buffer after the first message" do
          assert_equal({ [topic_name, 0] => { offsets: [0, 1, 2], eof: false } }, buffer_state)
        end

        it "expect not to wait for a seek in progress in another thread and not to drain" do
          held = Queue.new
          release = Queue.new

          kafka.define_singleton_method(:seek) do |_|
            held << true
            release.pop(timeout: 5)
          end

          holder = Thread.new { seek_to(1, 7) }
          assert held.pop(timeout: 5)

          poller = Thread.new { client.batch_poll }
          finished = poller.join(2)
          release << true
          [holder, poller].each { |thread| assert thread.join(5) }

          assert finished
          assert_empty drains
        end

        it "expect to drain without waiting and only as much as there is room for" do
          client.batch_poll

          assert_equal [[0], { max_items: 99 }], drains.first
        end
      end

      context "when batch polling is off" do
        let(:drained) { [fetched(0, 1), fetched(0, 2)] }
        let(:original_batch_polling) { Karafka::App.config.internal.connection.batch_polling }
        let(:client_without_batch_polling) { described_class.new(subscription_group, -> { true }) }

        before do
          original_batch_polling
          Karafka::App.config.internal.connection.batch_polling = false
          client_without_batch_polling.stubs(:kafka).returns(kafka)
        end

        after { Karafka::App.config.internal.connection.batch_polling = original_batch_polling }

        it "expect to poll messages one by one without draining" do
          offsets = []

          client_without_batch_polling.batch_poll.each do |_, _, messages|
            offsets << messages.map(&:offset)
          end

          assert_equal [[0]], offsets
          assert_empty drains
        end
      end

      context "when the first message fills the buffer" do
        let(:max_messages) { 1 }

        it "expect not to drain" do
          client.batch_poll

          assert_empty drains
        end
      end

      context "when nothing was polled" do
        before { stub_polls(-> {}) }

        it "expect not to drain" do
          client.batch_poll

          assert_empty drains
        end
      end

      context "when partition eof is in the middle of the drain" do
        let(:drained) { [fetched(0, 1), eof_error(0, 2), fetched(1, 0)] }

        it "expect to keep all the messages and mark the eof" do
          assert_equal(
            {
              [topic_name, 0] => { offsets: [0, 1], eof: true },
              [topic_name, 1] => { offsets: [0], eof: false }
            },
            buffer_state
          )
        end

        it "expect to finish the batch after the drain" do
          client.batch_poll

          assert_equal 1, polls.size
        end
      end

      context "when a message of the same partition comes after its eof" do
        let(:drained) { [eof_error(0, 1), fetched(0, 1)] }

        it "expect not to mark the partition as eof" do
          assert_equal({ [topic_name, 0] => { offsets: [0, 1], eof: false } }, buffer_state)
        end

        it "expect to continue polling" do
          client.batch_poll

          assert_equal 2, polls.size
        end
      end

      context "when a later partition stays at eof after the first one is cleared" do
        let(:drained) { [eof_error(0, 1), eof_error(1, 1), fetched(0, 1)] }

        it "expect to finish the batch after the drain" do
          client.batch_poll

          assert_equal 1, polls.size
        end
      end

      context "when messages are already in the buffer before the eof poll" do
        before do
          stub_polls(-> { first }, -> { raise eof_error(0, 1) })
          stub_drains(-> { [] }, -> { [eof_error(1, 0)] })
        end

        it "expect to drain only as much as there is room for after the eof" do
          client.batch_poll

          assert_equal [[[0], { max_items: 99 }]] * 2, drains
        end
      end

      context "when the blocking poll returns an eof" do
        let(:drained) { [eof_error(1, 0), fetched(2, 0), eof_error(2, 1)] }

        before { stub_polls(-> { raise eof_error(0, 0) }) }

        it "expect to drain the eof events of other partitions into the same batch" do
          assert_equal(
            {
              [topic_name, 0] => { offsets: [], eof: true },
              [topic_name, 1] => { offsets: [], eof: true },
              [topic_name, 2] => { offsets: [0], eof: true }
            },
            buffer_state
          )
        end

        it "expect to drain without waiting and to finish the batch after the drain" do
          client.batch_poll

          assert_equal [[[0], { max_items: 100 }]], drains
          assert_equal 1, polls.size
        end

        context "when the assignment changed during that poll" do
          before do
            stub_polls(
              lambda do
                rebalance(:assigned, 0)
                raise eof_error(0, 0)
              end
            )
          end

          it "expect not to drain" do
            client.batch_poll

            assert_empty drains
          end
        end
      end

      context "when many partitions reach eof in one drain" do
        let(:drained) { [fetched(1, 0), eof_error(0, 1), eof_error(1, 1)] }

        it "expect to mark all of them" do
          assert_equal(
            {
              [topic_name, 0] => { offsets: [0], eof: true },
              [topic_name, 1] => { offsets: [0], eof: true }
            },
            buffer_state
          )
        end
      end

      context "when there is no eof in the drain" do
        let(:drained) { [fetched(0, 1)] }

        it "expect to continue polling" do
          client.batch_poll

          assert_equal 2, polls.size
        end
      end

      context "when the drain has an unknown topic error and auto creation is on" do
        let(:drained) { [error, fetched(0, 1)] }

        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            config = group.kafka.merge("allow.auto.create.topics": true)
            group.stubs(:kafka).returns(config)
          end
        end

        it "expect to keep the messages after it" do
          assert_equal({ [topic_name, 0] => { offsets: [0, 1], eof: false } }, buffer_state)
        end

        it "expect to instrument only the unknown topic event" do
          client.batch_poll

          assert_equal(
            [
              {
                caller: client,
                subscription_group: subscription_group,
                topic: topic_name,
                error: error
              }
            ],
            events["client.topics.unknown"]
          )
          assert_empty events["error.occurred"]
        end
      end

      context "when the drain has an early reported error" do
        let(:error) { Rdkafka::RdkafkaError.new(-147) }
        let(:drained) { [error, fetched(0, 1)] }

        it "expect to keep the messages after it" do
          assert_equal({ [topic_name, 0] => { offsets: [0, 1], eof: false } }, buffer_state)
        end

        it "expect to report it as an error" do
          client.batch_poll

          assert_equal [reported], events["error.occurred"]
        end
      end

      context "when the drain has a retryable error that is not early reported" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT) }
        let(:drained) { [error, fetched(0, 1)] }

        it "expect to keep the messages after it" do
          assert_equal({ [topic_name, 0] => { offsets: [0, 1], eof: false } }, buffer_state)
        end

        it "expect not to report it as on the first attempt of a blocking poll" do
          client.batch_poll

          assert_empty events["error.occurred"]
        end

        context "when the time tracker does not allow a retry" do
          before { Karafka::TimeTrackers::Poll.any_instance.stubs(:retryable?).returns(false) }

          it "expect to report it as an error and raise it" do
            assert_same error, assert_raises(Rdkafka::RdkafkaError) { client.batch_poll }
            assert_equal [reported], events["error.occurred"]
          end
        end
      end

      context "when the drain has many errors and eofs" do
        let(:timed_out) do
          Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__TIMED_OUT)
        end

        let(:time_checks) { [] }

        before do
          Karafka::TimeTrackers::Poll
            .any_instance
            .stubs(:retryable?)
            .with { time_checks << true }
            .returns(true)

          client.batch_poll
        end

        context "when there are several errors" do
          let(:drained) { [timed_out, eof_error(1, 0), timed_out, fetched(1, 1)] }

          it "expect to check the time left once per drain, not per error" do
            assert_equal 1, time_checks.size
          end
        end

        context "when there are only eofs" do
          let(:drained) { [eof_error(1, 0), eof_error(2, 0), fetched(1, 1), fetched(2, 1)] }

          it "expect not to check the time left" do
            assert_empty time_checks
          end
        end
      end

      [-199, -155].each do |code|
        context "when the drain has a message that failed to build with #{code}" do
          let(:error) do
            Rdkafka::RdkafkaError.new(code, details: { topic: topic_name, partition: 0, offset: 2 })
          end

          let(:drained) { [fetched(0, 1), error, fetched(0, 3)] }

          it "expect to keep the messages around it" do
            assert_equal({ [topic_name, 0] => { offsets: [0, 1, 3], eof: false } }, buffer_state)
          end

          it "expect to report it" do
            client.batch_poll

            assert_equal [reported], events["error.occurred"]
          end

          context "when the batch has no time left for a retry" do
            before { subscription_group.stubs(:max_wait_time).returns(100) }

            it "expect to keep the messages around it as a blocking poll would retry it" do
              assert_equal({ [topic_name, 0] => { offsets: [0, 1, 3], eof: false } }, buffer_state)
            end
          end
        end
      end

      context "when a partition is revoked and assigned back inside of the drain" do
        let(:drained) { [fetched(0, 1), fetched(0, 2), fetched(1, 0)] }
        let(:position) { 3 }

        before do
          stub_drains(
            lambda do
              rebalance(:revoked, 0)
              rebalance(:assigned, 0)
              drained
            end
          )
        end

        it "expect to remove its drained messages" do
          assert_equal({ [topic_name, 1] => { offsets: [0], eof: false } }, buffer_state)
        end

        it "expect to seek it back to the first of them" do
          client.batch_poll

          assert_equal [[0, 1]], seeks
        end

        [[], [1]].each do |later|
          context "when an assign of #{later} without it follows inside of the drain" do
            before do
              stub_drains(
                lambda do
                  rebalance(:revoked, 0)
                  rebalance(:assigned, 0)
                  rebalance(:assigned, *later)
                  drained
                end
              )
            end

            it "expect to still seek it back" do
              client.batch_poll

              assert_equal [[0, 1]], seeks
            end
          end
        end

        context "when another partition is revoked after it inside of the drain" do
          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                rebalance(:assigned, 0)
                rebalance(:revoked, 1)
                drained
              end
            )
          end

          it "expect to still seek it back" do
            client.batch_poll

            assert_equal [[0, 1]], seeks
          end
        end

        context "when it is revoked again inside of the drain" do
          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                rebalance(:assigned, 0)
                rebalance(:revoked, 0)
                drained
              end
            )
          end

          it "expect not to seek it" do
            client.batch_poll

            assert_empty seeks
          end
        end

        context "when another revoked partition is assigned back after it inside of the drain" do
          let(:position) { 2 }

          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0, 1)
                rebalance(:assigned, 0)
                rebalance(:assigned, 1)
                [fetched(0, 1)]
              end
            )
          end

          it "expect to still seek it back" do
            client.batch_poll

            assert_equal [[0, 1]], seeks
          end
        end

        context "when only its eof was drained" do
          let(:first) { fetched(1, 0) }
          let(:drained) { [eof_error(0, 1)] }

          it "expect to keep the eof" do
            assert_equal(
              {
                [topic_name, 0] => { offsets: [], eof: true },
                [topic_name, 1] => { offsets: [0], eof: false }
              },
              buffer_state
            )
            assert_empty seeks
          end
        end

        context "when both its messages and its eof were drained" do
          let(:position) { 2 }

          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                rebalance(:assigned, 0)
                [fetched(0, 1), eof_error(0, 2)]
              end
            )
          end

          it "expect to seek it back without the eof, as it comes again after the messages" do
            assert_equal({}, buffer_state)
            assert_equal [[0, 1]], seeks
          end
        end

        context "when only the eof of a partition not assigned back was drained" do
          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0, 1)
                rebalance(:assigned, 0)
                [eof_error(1, 5)]
              end
            )
          end

          it "expect to drop the eof" do
            assert_equal({}, buffer_state)
          end
        end

        context "when another thread seeks while the drain seeks it back" do
          it "expect the other seek to wait for it" do
            assert_equal [[1], [1, 7]], seek_offsets_with_drain_seek_held(1)
          end
        end

        context "when the partition is sought between the drain call and its seek back" do
          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                rebalance(:assigned, 0)
                seek_to(0, 7)
                drained
              end
            )
          end

          it "expect not to overwrite that seek" do
            client.batch_poll

            assert_equal [[0, 7]], seeks
          end
        end

        context "when only a message from before the revocation was drained" do
          let(:first) { fetched(0, 5) }
          let(:drained) { [fetched(0, 6)] }
          let(:position) { 5 }

          it "expect not to seek forward past the restart point" do
            client.batch_poll

            assert_empty seeks
          end
        end
      end

      context "when a partition is assigned without a revoke inside of the drain" do
        let(:first) { fetched(0, 5) }
        let(:drained) { [fetched(0, 3), fetched(0, 4), fetched(1, 0)] }
        let(:position) { 5 }

        before do
          stub_drains(
            lambda do
              rebalance(:assigned, 0)
              drained
            end
          )
        end

        it "expect to keep only its messages from the new assignment and not to seek it" do
          assert_equal(
            {
              [topic_name, 0] => { offsets: [3, 4], eof: false },
              [topic_name, 1] => { offsets: [0], eof: false }
            },
            buffer_state
          )
          assert_empty seeks
        end
      end

      context "when the drain goes back in offsets without a seek" do
        let(:first) { fetched(0, 300) }
        let(:drained) { [fetched(0, 0), fetched(0, 1)] }
        let(:position) { 301 }

        it "expect to seek the stale position to right after the last drained message" do
          client.batch_poll

          assert_equal [[0, 2]], seeks
        end

        context "when the position is already right after the last drained message" do
          let(:position) { 2 }

          it "expect not to seek" do
            client.batch_poll

            assert_empty seeks
          end
        end

        context "when the partition was revoked in an earlier batch" do
          before do
            stub_polls(-> { fetched(0, 300) }, -> { fetched(1, 0) }, -> {})
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                []
              end,
              -> { drained }
            )
          end

          it "expect not to compare its drained messages with offsets from before" do
            2.times { client.batch_poll }

            assert_equal 2, drains.size
            assert_empty position_checks
          end
        end

        context "when another thread seeks while the drain aligns the position" do
          it "expect the other seek to wait for it" do
            assert_equal [[2], [2, 7]], seek_offsets_with_drain_seek_held(2)
          end
        end

        context "when the partition is sought between the drain call and its seek" do
          before do
            stub_drains(
              lambda do
                seek_to(0, 7)
                drained
              end
            )
          end

          it "expect not to overwrite that seek" do
            client.batch_poll

            assert_equal [[0, 7]], seeks
          end
        end

        context "when another partition is sought between the drain call and its seek" do
          before do
            stub_drains(
              lambda do
                seek_to(1, 7)
                drained
              end
            )
          end

          it "expect to seek the stale position" do
            client.batch_poll

            assert_equal [[1, 7], [0, 2]], seeks
          end
        end

        context "when the partition is paused between the drain call and its seek" do
          before do
            client.stubs(:internal_commit_offsets)
            kafka.stubs(
              pause: nil,
              assignment: { topic_name => [Rdkafka::Consumer::Partition.new(0, nil)] }
            )
          end

          context "when it is paused with an offset" do
            before do
              stub_drains(
                lambda do
                  client.pause(topic_name, 0, 7)
                  drained
                end
              )
            end

            it "expect not to overwrite the seek of that pause" do
              client.batch_poll

              assert_equal [[0, 7]], seeks
            end
          end

          context "when it is paused without an offset" do
            before do
              stub_drains(
                lambda do
                  client.pause(topic_name, 0)
                  drained
                end
              )
            end

            it "expect to seek the stale position" do
              client.batch_poll

              assert_equal [[0, 2]], seeks
            end
          end
        end

        context "when the partition was sought before the drain call" do
          before { seek_to(0, 7) }

          it "expect to seek the stale position" do
            client.batch_poll

            assert_equal [[0, 7], [0, 2]], seeks
          end
        end

        context "when the rewound partition is revoked inside of the drain" do
          let(:drained) { [fetched(0, 0)] }

          before do
            stub_drains(
              lambda do
                rebalance(:revoked, 0)
                drained
              end
            )
          end

          it "expect not to seek it" do
            client.batch_poll

            assert_empty seeks
          end
        end

        context "when only the blocking poll goes back in offsets" do
          before do
            stub_polls(-> { fetched(0, 300) }, -> {}, -> { fetched(0, 0) }, -> {})
            stub_drains(-> { [] }, -> { [fetched(1, 0)] })
          end

          it "expect not to check the position" do
            2.times { client.batch_poll }

            assert_equal 2, drains.size
            assert_empty position_checks
          end
        end

        context "when the drain goes forward" do
          let(:first) { fetched(0, 0) }
          let(:drained) { [fetched(0, 1), fetched(0, 2)] }

          it "expect not to check the position" do
            client.batch_poll

            assert_empty position_checks
          end
        end
      end

      context "when the drain has an error that cannot be retried" do
        let(:drained) { [fetched(0, 1), error] }

        let(:subscription_group) do
          build(:routing_subscription_group).tap do |group|
            config = group.kafka.merge("allow.auto.create.topics": false)
            group.stubs(:kafka).returns(config)
          end
        end

        before { Karafka::App.stubs(:running?).returns(false) }

        it "expect to report it as an error and raise it" do
          assert_same error, assert_raises(Rdkafka::RdkafkaError) { client.batch_poll }
          assert_equal [reported], events["error.occurred"]
        end
      end

      context "when the drain error action is not supported" do
        let(:classifier_class) { Karafka::Connection::ConsumerGroups::PollErrorClassifier }
        let(:decision) { classifier_class::Decision.new(action: :unsupported, report: false) }
        let(:drained) { [fetched(0, 1), error] }

        let(:client) do
          classifier_class.stubs(:new).returns(
            stub(call: decision).responds_like_instance_of(classifier_class)
          )

          described_class.new(subscription_group, -> { true })
        end

        it "expect to raise the unsupported case error" do
          assert_raises(Karafka::Errors::UnsupportedCaseError) { client.batch_poll }
        end
      end

      context "when partitions are revoked inside of the drain" do
        let(:drained) { [fetched(0, 1), fetched(1, 0), fetched(1, 0)] }

        before do
          stub_drains(
            lambda do
              rebalance(:revoked, 0)
              drained
            end
          )
        end

        it "expect to remove the drained messages of the revoked partitions and duplicates" do
          assert_equal({ [topic_name, 1] => { offsets: [0], eof: false } }, buffer_state)
        end
      end

      context "when partitions were revoked and assigned back during the first poll" do
        let(:drained) { [fetched(0, 1)] }

        before do
          stub_polls(
            lambda do
              rebalance(:revoked, 0)
              rebalance(:assigned, 0)
              first
            end
          )
        end

        it "expect to keep the message of the new assignment and not to drain" do
          assert_equal({ [topic_name, 0] => { offsets: [0], eof: false } }, buffer_state)
          assert_empty drains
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

      before do
        subscription_group.stubs(:max_wait_time).returns(1_000)
        stub_drains(-> { [] })
      end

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

      context "when the batch with the assignment ended without messages and more are prefetched" do
        before do
          stub_polls(
            -> { assign_and_return.call(nil) },
            -> { messages[0] },
            -> { messages[1] },
            -> {}
          )
          stub_drains(-> { [messages[2]] })
        end

        it "expect to end the next batch on its first message without draining" do
          assert_equal [0, 1, 2], batch_sizes
          assert_equal 1, drains.size
        end
      end

      context "when the batch with the assignment ended without messages and the next gets an eof" do
        let(:eof) do
          Rdkafka::RdkafkaError.new(-191, details: { topic: topic_name, partition: 0, offset: 5 })
        end

        before do
          stub_polls(-> { assign_and_return.call(nil) }, -> { raise eof })
          stub_drains(-> { [messages[1]] })
        end

        it "expect not to drain after the eof" do
          assert_equal([0, 0], Array.new(2) { client.batch_poll.size })
          assert_empty drains
        end
      end

      context "when a drain revokes the partitions of its batch and gets an assignment" do
        let(:revoked_message) do
          build(:kafka_fetched_message, topic: topic_name, partition: 2, offset: 0)
        end

        before do
          stub_polls(
            -> { revoked_message },
            -> { messages[0] },
            -> { messages[1] },
            -> {}
          )
          stub_drains(
            lambda do
              rebalance(:revoked, 2)
              rebalance(:assigned, 0, 1)
              []
            end,
            -> { [] }
          )
        end

        it "expect to end the next batch on its first message" do
          assert_equal [0, 1, 1], batch_sizes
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
