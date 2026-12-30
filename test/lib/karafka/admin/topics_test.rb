# frozen_string_literal: true

describe_current do
  let(:topic_name) { generate_topic_name }
  let(:topics) { Karafka::Admin.cluster_info.topics.map { |tp| tp[:topic_name] } }

  describe "#create and #cluster_info" do
    context "when creating topic with one partition" do
      before { described_class.create(topic_name, 1, 1) }

      it { assert_includes topics, topic_name }
    end

    context "when creating topic with invalid setup" do
      it do
        assert_raises(Rdkafka::RdkafkaError) { described_class.create("%^&*", 1, 1) }
      end
    end

    context "when creating topic with two partitions" do
      before { described_class.create(topic_name, 2, 1) }

      it { assert_includes topics, topic_name }
    end

    # This spec is slow. We test such case to make sure that it does not timeout. It used to
    # timeout because of a bug that would make Karafka wait not long enough and would overload
    # Kafka with queries.
    context "when creating topic with many partition" do
      before { described_class.create(topic_name, 500, 1) }

      it { assert_includes topics, topic_name }
    end

    context "when only validating the topic creation" do
      before { described_class.create(topic_name, 2, 1, validate_only: true) }

      it { refute_includes topics, topic_name }
    end

    context "when only validating the creation of a topic that already exists" do
      before { described_class.create(topic_name, 1, 1) }

      it do
        error = assert_raises(Rdkafka::RdkafkaError) do
          described_class.create(topic_name, 2, 1, validate_only: true)
        end

        assert_match(/topic_already_exists/, error.message)
      end
    end

    context "when only validating the creation of a topic with an invalid config" do
      it do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create(topic_name, 1, 1, { "cleanup.policy" => "na" }, validate_only: true)
        end
      end

      it "expect not to create it" do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create(topic_name, 1, 1, { "cleanup.policy" => "na" }, validate_only: true)
        end

        refute_includes topics, topic_name
      end
    end

    context "when creating topic with the admin timeouts" do
      let(:rdkafka_calls) { [] }

      before do
        original_new = Karafka::Connection::Proxy.method(:new)
        calls = rdkafka_calls

        Karafka::Connection::Proxy.define_singleton_method(:new) do |*args|
          original_new.call(*args).tap do |proxy|
            next unless proxy.wrapped.is_a?(Rdkafka::Admin)

            proxy.wrapped.define_singleton_method(:create_topic) do |*c_args, **c_kwargs|
              calls << [c_args, c_kwargs]
              super(*c_args, **c_kwargs)
            end
          end
        end

        described_class.create(
          topic_name,
          1,
          1,
          operation_timeout: 10_000,
          request_timeout: 15_000
        )
      end

      after { Karafka::Connection::Proxy.singleton_class.remove_method(:new) }

      it { assert_includes topics, topic_name }

      it "expect to pass them to rdkafka" do
        assert_equal(
          [
            [
              [topic_name, 1, 1, {}],
              { validate_only: false, operation_timeout_ms: 10_000, request_timeout_ms: 15_000 }
            ]
          ],
          rdkafka_calls
        )
      end
    end

    context "when creating topic with a topic config given without braces" do
      let(:cleanup_policy) do
        resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: topic_name)

        Karafka::Admin::Configs.describe(resource).first.configs.find do |config|
          config.name == "cleanup.policy"
        end.value
      end

      before { described_class.create(topic_name, 1, 1, "cleanup.policy" => "compact") }

      it { assert_includes topics, topic_name }
      it { assert_equal "compact", cleanup_policy }
    end

    context "when creating topic with a topic config given with and without braces" do
      let(:configs) do
        resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: topic_name)

        Karafka::Admin::Configs.describe(resource).first.configs.to_h do |config|
          [config.name, config.value]
        end
      end

      before do
        described_class.create(
          topic_name,
          1,
          1,
          { "cleanup.policy" => "compact" },
          "retention.ms" => "86400000"
        )
      end

      it { assert_equal "compact", configs["cleanup.policy"] }
      it { assert_equal "86400000", configs["retention.ms"] }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.create(null_name, 1, 1)
        end

        assert_empty calls
      end
    end
  end

  describe "#delete and #cluster_info" do
    before do
      described_class.create(topic_name, 2, 1)
      described_class.delete(topic_name)
    end

    it { refute_includes topics, topic_name }

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.delete(null_name)
        end

        assert_empty calls
      end
    end
  end

  describe "#read" do
    let(:reading) { described_class.read(topic_name, partition, count, offset) }

    let(:partition) { 0 }
    let(:count) { 1 }
    let(:offset) { -1 }

    context "when trying to read non-existing topic" do
      it { assert_raises(Rdkafka::RdkafkaError) { reading } }
    end

    context "when trying to read non-existing partition" do
      let(:partition) { 1 }

      before { described_class.create(topic_name, 1, 1) }

      it { assert_raises(Rdkafka::RdkafkaError) { reading } }
    end

    context "when trying to read empty topic" do
      before do
        described_class.create(topic_name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { assert_equal 0, reading.size }
    end

    context "when trying to read more than in topic" do
      let(:count) { 100 }

      before do
        described_class.create(topic_name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1")
      end

      it { assert_equal 1, reading.size }
      it { assert_equal 0, reading.first.offset }
      it { assert_equal "1", reading.first.raw_payload }
    end

    context "when trying to read data from topic with only aborted transactions" do
      let(:count) { 100 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.transactional.transaction do
          # Sync so the abort cannot leave the transaction open on the broker and fence the producer
          PRODUCERS.transactional.produce_many_sync(messages)
          raise(WaterDrop::AbortTransaction)
        end
      end

      it { assert_equal 0, reading.size }
    end

    context "when trying to read data from topic with only committed transactions" do
      let(:count) { 100 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.transactional.produce_many_sync(messages)
        # Give the transaction some time to finalize under load
        sleep(1)
      end

      it { assert_equal 10, reading.size }
      it { assert_equal 0, reading.first.offset }
      it { assert_equal "0", reading.first.raw_payload }
    end

    context "when trying to read data from topic with messages and aborted transactions" do
      let(:count) { 100 }

      before do
        described_class.create(topic_name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "-1")

        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.transactional.transaction do
          # Sync so the abort cannot leave the transaction open on the broker and fence the producer
          PRODUCERS.transactional.produce_many_sync(messages)
          raise(WaterDrop::AbortTransaction)
        end
      end

      it { assert_equal 1, reading.size }
      it { assert_equal 0, reading.first.offset }
      it { assert_equal "-1", reading.first.raw_payload }
    end

    context "when trying to read less than in topic" do
      let(:count) { 5 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 5, reading.size }
      it { assert_equal 5, reading.first.offset }
      it { assert_equal 9, reading.last.offset }
      it { assert_equal "5", reading.first.raw_payload }
      it { assert_equal "9", reading.last.raw_payload }
    end

    context "when trying to read from a non-existing offset" do
      let(:count) { 5 }
      let(:offset) { 100 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 0, reading.size }
    end

    context "when trying to get too much data from a custom offset" do
      let(:count) { 1_000 }
      let(:offset) { 3 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 7, reading.size }
      it { assert_equal 9, reading.last.offset }
      it { assert_equal 3, reading.first.offset }
    end

    context "when trying to get some data with a custom offset" do
      let(:count) { 3 }
      let(:offset) { 3 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 3, reading.size }
      it { assert_equal 5, reading.last.offset }
      it { assert_equal 3, reading.first.offset }
    end

    context "when trying to read from topic that is part of the routing" do
      let(:created_custom_deserializer) { ->(msg) { msg } }
      let(:count) { 1 }

      before do
        custom_deserializer = created_custom_deserializer
        defined_topic_name = topic_name

        Karafka::App.config.internal.routing.builder.clear

        Karafka::App.config.internal.routing.builder.draw do
          topic defined_topic_name do
            consumer Class.new(Karafka::BaseConsumer)
            deserializer custom_deserializer
          end
        end

        described_class.create(topic_name, 1, 1)
        messages = Array.new(1) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it "expect to assign proper deserializer to messages" do
        assert_equal created_custom_deserializer, reading.first.deserializers.payload
      end

      it "expect to user proper routes topic assigned to messages" do
        assert_equal topic_name, reading.first.topic
      end
    end

    context "when trying to read empty topic from the future" do
      let(:offset) { Time.now + 60 }

      before do
        described_class.create(topic_name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { assert_equal 0, reading.size }
    end

    context "when trying to read topic with data from the future" do
      let(:offset) { Time.now + 60 }

      before do
        described_class.create(topic_name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1")
      end

      # No message exists at or after the requested time, so nothing matches - the existing
      # (older) messages must not be returned as if they did
      it { assert_equal 0, reading.size }
    end

    context "when reading from far in the past" do
      let(:count) { 10 }
      let(:offset) { Time.now - (60 * 5) }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(20) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 10, reading.size }
      it { assert_equal 9, reading.last.offset }
      it { assert_equal 0, reading.first.offset }
    end

    context "when reading from far in the past on a higher partition" do
      let(:count) { 10 }
      let(:offset) { Time.now - (60 * 5) }
      let(:partition) { 5 }

      before do
        described_class.create(topic_name, partition + 1, 1)
        messages = Array.new(20) do |i|
          { topic: topic_name, payload: i.to_s, partition: partition }
        end

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 10, reading.size }
      it { assert_equal 9, reading.last.offset }
      it { assert_equal 0, reading.first.offset }
      it { assert_equal partition, reading.first.partition }
    end

    context "when reading from far in the past and trying to read more than present" do
      let(:count) { 1_000 }
      let(:offset) { Time.now - (60 * 5) }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 10, reading.size }
      it { assert_equal 9, reading.last.offset }
      it { assert_equal 0, reading.first.offset }
    end

    context "when reading from a negative offset to read few messages" do
      let(:count) { 2 }
      let(:offset) { -2 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(20) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 2, reading.size }
      it { assert_equal 18, reading.last.offset }
      it { assert_equal 17, reading.first.offset }
    end

    context "when reading from a too low negative offset to read few messages" do
      let(:count) { 2 }
      let(:offset) { -10_000 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(20) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 2, reading.size }
      it { assert_equal 1, reading.last.offset }
      it { assert_equal 0, reading.first.offset }
    end

    # This may be a bit counter-intuitive in the first place.
    # We move the offset by -2 + 1 plus the requested count so we move it by 102 from high
    # watermark offset
    context "when reading from a negative offset to read a lot but not enough data" do
      let(:count) { 100 }
      let(:offset) { -2 }

      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(20) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 20, reading.size }
      it { assert_equal 19, reading.last.offset }
      it { assert_equal 0, reading.first.offset }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_consumer).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.read(null_name, 0, 1)
        end

        assert_empty calls
      end
    end
  end

  describe "#create_partitions and #cluster_info" do
    context "when scaling a topic that does not exist" do
      it do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create_partitions(SecureRandom.uuid, 2)
        end
      end
    end

    context "when trying to downscale partitions" do
      before { described_class.create(topic_name, 2, 1) }

      it do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create_partitions(topic_name, 1)
        end
      end
    end

    context "when trying to match existing partitions" do
      before { described_class.create(topic_name, 2, 1) }

      it do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create_partitions(topic_name, 2)
        end
      end
    end

    context "when trying to upscale partitions" do
      let(:details) do
        Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == topic_name }
      end

      before do
        described_class.create(topic_name, 2, 1)
        described_class.create_partitions(topic_name, 7)
      end

      it "expect to create them" do
        assert_equal 7, details[:partition_count]
      end
    end

    context "when only validating the partitions upscale" do
      let(:details) do
        Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == topic_name }
      end

      before do
        described_class.create(topic_name, 2, 1)
        described_class.create_partitions(topic_name, 7, validate_only: true)
      end

      it "expect not to create them" do
        assert_equal 2, details[:partition_count]
      end
    end

    context "when only validating the partitions downscale" do
      before { described_class.create(topic_name, 2, 1) }

      it do
        assert_raises(Rdkafka::RdkafkaError) do
          described_class.create_partitions(topic_name, 1, validate_only: true)
        end
      end
    end

    context "when upscaling partitions with the admin timeouts" do
      let(:rdkafka_calls) { [] }
      let(:details) do
        Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == topic_name }
      end

      before do
        described_class.create(topic_name, 2, 1)

        original_new = Karafka::Connection::Proxy.method(:new)
        calls = rdkafka_calls

        Karafka::Connection::Proxy.define_singleton_method(:new) do |*args|
          original_new.call(*args).tap do |proxy|
            next unless proxy.wrapped.is_a?(Rdkafka::Admin)

            proxy.wrapped.define_singleton_method(:create_partitions) do |*c_args, **c_kwargs|
              calls << [c_args, c_kwargs]
              super(*c_args, **c_kwargs)
            end
          end
        end

        described_class.create_partitions(
          topic_name,
          3,
          operation_timeout: 10_000,
          request_timeout: 15_000
        )
      end

      after { Karafka::Connection::Proxy.singleton_class.remove_method(:new) }

      it { assert_equal 3, details[:partition_count] }

      it "expect to pass them to rdkafka" do
        assert_equal(
          [
            [
              [topic_name, 3],
              { validate_only: false, operation_timeout_ms: 10_000, request_timeout_ms: 15_000 }
            ]
          ],
          rdkafka_calls
        )
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.create_partitions(null_name, 2)
        end

        assert_empty calls
      end
    end
  end

  describe "#info" do
    context "when given topic does not exist" do
      it { assert_raises(Rdkafka::RdkafkaError) { described_class.info(topic_name) } }
    end

    context "when given topic exists" do
      before { described_class.create(topic_name, 2, 1) }

      it do
        info = described_class.info(topic_name)

        assert_equal 2, info[:partition_count]
        assert_equal topic_name, info[:topic_name]
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.info(null_name)
        end

        assert_empty calls
      end
    end
  end

  describe "#describe" do
    let(:topic) { described_class.describe(topic_name).first }

    context "when given topic does not exist" do
      it "returns it with the error instead of raising" do
        assert_equal topic_name, topic[:name]
        assert_nil topic[:topic_id]
        assert_equal [], topic[:partitions]
        assert_equal :unknown_topic_or_part, topic[:error].code
      end
    end

    context "when given topic exists" do
      before { described_class.create(topic_name, 2, 1) }

      it "returns its topic id and partitions with leaders and replicas" do
        assert_nil topic[:error]
        assert_kind_of String, topic[:topic_id]
        assert_same false, topic[:internal]
        assert_equal [0, 1], topic[:partitions].map { |partition| partition[:partition] }

        leader = topic[:partitions].first[:leader]

        %i[id host port rack].each { |key| assert_includes leader, key }

        assert_equal 1, topic[:partitions].first[:replicas].size
        assert_nil topic[:authorized_operations]
      end
    end

    context "when authorized operations are requested" do
      let(:topic) do
        described_class.describe(topic_name, include_authorized_operations: true).first
      end

      before { described_class.create(topic_name, 1, 1) }

      it "returns them as symbols" do
        assert_includes topic[:authorized_operations], :read
        assert_includes topic[:authorized_operations], :write

        topic[:authorized_operations].each { |operation| assert_kind_of Symbol, operation }
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.describe(topic_name, null_name)
        end

        assert_empty calls
      end
    end
  end

  describe "#describe with multiple topics" do
    let(:described) { described_class.describe(*topic_names) }

    let(:missing_name) { generate_topic_name }
    let(:topic_names) { [missing_name, topic_name] }

    before { described_class.create(topic_name, 1, 1) }

    it "describes existing topics even when one of them does not exist" do
      assert_equal topic_names, described.map { |topic| topic[:name] }
      assert_equal :unknown_topic_or_part, described.first[:error].code
      assert_nil described.last[:error]
      assert_equal 1, described.last[:partitions].size
    end

    context "when the same topic is requested more than once" do
      let(:topic_names) { [topic_name, topic_name] }

      it "returns one entry per requested name" do
        assert_equal [topic_name, topic_name], described.map { |topic| topic[:name] }
        assert_equal [nil, nil], described.map { |topic| topic[:error] }
      end
    end

    context "when no topics are requested" do
      let(:topic_names) { [] }

      it { assert_equal [], described }
    end

    context "when the topics are given as an array" do
      let(:described) { described_class.describe(topic_names) }

      it { assert_equal topic_names, described.map { |topic| topic[:name] } }
    end
  end

  describe "#read_partition_offsets" do
    let(:result) do
      described_class.read_partition_offsets(
        { topic_name => [{ partition: 0, offset: :earliest }] }
      )
    end

    context "when topic does not exist" do
      it { assert_raises(Rdkafka::RdkafkaError) { result } }
    end

    context "when topic exists and is empty" do
      before do
        described_class.create(topic_name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading partition offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { assert_kind_of Array, result }
      it { assert_equal 1, result.size }
      it { assert_equal topic_name, result.first[:topic] }
      it { assert_equal 0, result.first[:partition] }
      it { assert_equal 0, result.first[:offset] }
    end

    context "when topic exists and has messages" do
      before do
        described_class.create(topic_name, 1, 1)
        PRODUCERS.regular.produce_many_sync(Array.new(5) { { topic: topic_name, payload: "x" } })
      end

      context "with :earliest" do
        let(:result) do
          described_class.read_partition_offsets(
            { topic_name => [{ partition: 0, offset: :earliest }] }
          )
        end

        it { assert_equal 0, result.first[:offset] }
      end

      context "with :latest" do
        let(:result) do
          described_class.read_partition_offsets(
            { topic_name => [{ partition: 0, offset: :latest }] }
          )
        end

        it { assert_equal 5, result.first[:offset] }
      end

      context "with multiple partitions in one call" do
        let(:name2) { generate_topic_name }

        before do
          described_class.create(name2, 1, 1)
          PRODUCERS.regular.produce_many_sync(Array.new(3) { { topic: name2, payload: "x" } })
        end

        let(:result) do
          described_class.read_partition_offsets(
            { topic_name => [{ partition: 0, offset: :latest }],
              name2 => [{ partition: 0, offset: :latest }] }
          )
        end

        it { assert_equal 2, result.size }
        it { assert_equal 5, result.find { |r| r[:topic] == topic_name }[:offset] }
        it { assert_equal 3, result.find { |r| r[:topic] == name2 }[:offset] }
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.read_partition_offsets({ null_name => [{ partition: 0, offset: :latest }] })
        end

        assert_empty calls
      end
    end
  end

  describe "#delete_records" do
    let(:result) do
      described_class.delete_records({ topic_name => [{ partition: 0, offset: offset }] })
    end

    let(:offset) { 3 }

    context "when topic does not exist" do
      it { assert_raises(Rdkafka::RdkafkaError) { result } }
    end

    context "when topic exists and has messages" do
      before do
        described_class.create(topic_name, 2, 1)
        PRODUCERS.regular.produce_many_sync(
          Array.new(5) { { topic: topic_name, payload: "x", partition: 0 } }
        )
      end

      it { assert_equal [{ topic: topic_name, partition: 0, offset: 3 }], result }

      it "moves the low watermark and keeps the messages from the offset onwards" do
        result

        assert_equal [3, 5], described_class.read_watermark_offsets(topic_name, 0)
        assert_equal [3, 4], described_class.read(topic_name, 0, 10, 0).map(&:offset)
      end

      context "with :end" do
        let(:offset) { :end }

        it { assert_equal [{ topic: topic_name, partition: 0, offset: 5 }], result }
      end

      context "with offset above the high watermark" do
        let(:offset) { 100 }

        it "raises and keeps the messages" do
          error = assert_raises(Rdkafka::RdkafkaError) { result }

          assert_equal :offset_out_of_range, error.code
          assert_equal [0, 5], described_class.read_watermark_offsets(topic_name, 0)
        end
      end

      context "with a partition that does not exist" do
        let(:result) do
          described_class.delete_records({ topic_name => [{ partition: 5, offset: 1 }] })
        end

        it { assert_raises(Rdkafka::RdkafkaError) { result } }
      end

      context "with multiple partitions in one call" do
        let(:result) do
          described_class.delete_records(
            { topic_name => [{ partition: 0, offset: 2 }, { partition: 1, offset: :end }] }
          )
        end

        it { assert_equal 2, result.size }
        it { assert_equal 2, result.find { |r| r[:partition] == 0 }[:offset] }
        it { assert_equal 0, result.find { |r| r[:partition] == 1 }[:offset] }
      end

      context "with multiple partitions in one call and one of them failing" do
        let(:result) do
          described_class.delete_records(
            { topic_name => [{ partition: 0, offset: 3 }, { partition: 1, offset: 100 }] }
          )
        end

        it "raises naming the failed partition and still deletes from the other one" do
          error = assert_raises(Rdkafka::RdkafkaTopicPartitionListError) { result }

          assert_equal :offset_out_of_range, error.code
          assert_includes error.message, "partition 1 of '#{topic_name}'"

          partitions = error.topic_partition_list.to_h.fetch(topic_name)

          assert_equal 3, partitions.find { |p| p.partition == 0 }.offset
          assert_equal(
            Rdkafka::Bindings::RD_KAFKA_RESP_ERR_NO_ERROR,
            partitions.find { |p| p.partition == 0 }.err
          )
          assert_equal(
            :offset_out_of_range,
            Rdkafka::RdkafkaError.new(partitions.find { |p| p.partition == 1 }.err).code
          )

          assert_equal [3, 5], described_class.read_watermark_offsets(topic_name, 0)
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.delete_records(null_name => [{ partition: 0, offset: 1 }])
        end

        assert_empty calls
      end
    end
  end

  describe "#read_watermark_offsets" do
    let(:offsets) { described_class.read_watermark_offsets(topic_name, partition) }

    let(:partition) { 0 }

    context "when trying to read non-existing topic" do
      it { assert_raises(Rdkafka::RdkafkaError) { offsets } }
    end

    context "when trying to read non-existing partition" do
      let(:partition) { 1 }

      before { described_class.create(topic_name, 1, 1) }

      it { assert_raises(Rdkafka::RdkafkaError) { offsets } }
    end

    context "when getting watermarks from an empty partition" do
      before do
        described_class.create(topic_name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Querying watermark offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { assert_equal 0, offsets.first }
      it { assert_equal 0, offsets.last }
    end

    context "when getting watermarks from partition with data (not compacted)" do
      before do
        described_class.create(topic_name, 1, 1)
        messages = Array.new(10) { |i| { topic: topic_name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { assert_equal 0, offsets.first }
      it { assert_equal 10, offsets.last }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.read_watermark_offsets(null_name, 0)
        end

        assert_empty calls
      end
    end
  end

  describe "#read_watermark_offsets with hash argument" do
    let(:offsets) { described_class.read_watermark_offsets(topics_with_partitions) }

    let(:name2) { generate_topic_name }

    context "when querying single topic with single partition" do
      let(:topics_with_partitions) { { topic_name => [0] } }

      before do
        described_class.create(topic_name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Querying watermark offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it "expect to return correct structure" do
        assert_equal({ topic_name => { 0 => [0, 0] } }, offsets)
      end
    end

    context "when querying single topic with multiple partitions" do
      let(:topics_with_partitions) { { topic_name => [0, 1, 2] } }

      before do
        described_class.create(topic_name, 3, 1)
        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "test", partition: 1)

        # The produce above only warms up partition 1's leader; partitions 0 and 2 are queried
        # while still empty and can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it "expect to return correct structure for all partitions" do
        result = offsets

        assert_equal [0, 0], result[topic_name][0]
        assert_equal [0, 1], result[topic_name][1]
        assert_equal [0, 0], result[topic_name][2]
      end
    end

    context "when querying multiple topics with multiple partitions" do
      let(:topics_with_partitions) { { topic_name => [0, 1], name2 => [0] } }

      before do
        described_class.create(topic_name, 2, 1)
        described_class.create(name2, 1, 1)

        messages1 = Array.new(5) { |i| { topic: topic_name, payload: i.to_s, partition: 0 } }
        messages2 = Array.new(3) { |i| { topic: topic_name, payload: i.to_s, partition: 1 } }
        messages3 = Array.new(10) { |i| { topic: name2, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages1)
        PRODUCERS.regular.produce_many_sync(messages2)
        PRODUCERS.regular.produce_many_sync(messages3)
      end

      it "expect to return correct structure for all topics and partitions" do
        result = offsets

        assert_equal [0, 5], result[topic_name][0]
        assert_equal [0, 3], result[topic_name][1]
        assert_equal [0, 10], result[name2][0]
      end
    end

    context "when querying non-existing topic" do
      let(:topics_with_partitions) { { "non-existing" => [0] } }

      it { assert_raises(Rdkafka::RdkafkaError) { offsets } }
    end

    context "when querying non-existing partition" do
      let(:topics_with_partitions) { { topic_name => [999] } }

      before { described_class.create(topic_name, 1, 1) }

      it { assert_raises(Rdkafka::RdkafkaError) { offsets } }
    end

    context "when querying empty topics" do
      let(:topics_with_partitions) { { topic_name => [0, 1], name2 => [0, 1, 2] } }

      before do
        described_class.create(topic_name, 2, 1)
        described_class.create(name2, 3, 1)

        # Unlike the sibling contexts, this one produces no messages, so there is no produce_sync
        # to block until the freshly-created partitions have a leader. Querying watermark offsets
        # immediately can race leader election and raise `not_leader_for_partition` under load.
        wait_if_needed
      end

      it "expect to return correct structure with zero offsets" do
        result = offsets

        assert_equal [0, 0], result[topic_name][0]
        assert_equal [0, 0], result[topic_name][1]
        assert_equal [0, 0], result[name2][0]
        assert_equal [0, 0], result[name2][1]
        assert_equal [0, 0], result[name2][2]
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:calls) { [] }

      before do
        instance.stubs(:with_admin).with { |*args| calls << args }
        described_class.stubs(:new).returns(instance)
      end

      it "expect to raise without calling Kafka" do
        assert_raises(Karafka::Errors::InvalidArgumentError) do
          described_class.read_watermark_offsets({ null_name => [0] })
        end

        assert_empty calls
      end
    end
  end
end
