# frozen_string_literal: true

RSpec.describe_current do
  let(:name) { generate_topic_name }
  let(:topics) { Karafka::Admin.cluster_info.topics.map { |tp| tp[:topic_name] } }

  describe "#create and #cluster_info" do
    context "when creating topic with one partition" do
      before { described_class.create(name, 1, 1) }

      it { expect(topics).to include(name) }
    end

    context "when creating topic with invalid setup" do
      it do
        expect { described_class.create("%^&*", 1, 1) }
          .to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when creating topic with two partitions" do
      before { described_class.create(name, 2, 1) }

      it { expect(topics).to include(name) }
    end

    # This spec is slow. We test such case to make sure that it does not timeout. It used to
    # timeout because of a bug that would make Karafka wait not long enough and would overload
    # Kafka with queries.
    context "when creating topic with many partition" do
      before { described_class.create(name, 500, 1) }

      it { expect(topics).to include(name) }
    end

    context "when only validating the topic creation" do
      before { described_class.create(name, 2, 1, validate_only: true) }

      it { expect(topics).not_to include(name) }
    end

    context "when only validating the creation of a topic that already exists" do
      before { described_class.create(name, 1, 1) }

      it do
        expect { described_class.create(name, 2, 1, validate_only: true) }
          .to raise_error(Rdkafka::RdkafkaError, /topic_already_exists/)
      end
    end

    context "when only validating the creation of a topic with an invalid config" do
      it do
        expect { described_class.create(name, 1, 1, { "cleanup.policy" => "na" }, validate_only: true) }
          .to raise_error(Rdkafka::RdkafkaError)
      end

      it "expect not to create it" do
        expect { described_class.create(name, 1, 1, { "cleanup.policy" => "na" }, validate_only: true) }
          .to raise_error(Rdkafka::RdkafkaError)

        expect(topics).not_to include(name)
      end
    end

    context "when creating topic with the admin timeouts" do
      let(:rdkafka_calls) { [] }

      before do
        allow_any_instance_of(Rdkafka::Admin)
          .to receive(:create_topic)
          .and_wrap_original do |original, *args, **kwargs|
            rdkafka_calls << [args, kwargs]
            original.call(*args, **kwargs)
          end

        described_class.create(
          name,
          1,
          1,
          operation_timeout_ms: 10_000,
          request_timeout_ms: 15_000
        )
      end

      it { expect(topics).to include(name) }

      it "expect to pass them to rdkafka" do
        expect(rdkafka_calls).to eq(
          [
            [
              [name, 1, 1, {}],
              { validate_only: false, operation_timeout_ms: 10_000, request_timeout_ms: 15_000 }
            ]
          ]
        )
      end
    end

    context "when creating topic with a topic config given without braces" do
      let(:cleanup_policy) do
        resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: name)

        Karafka::Admin::Configs.describe(resource).first.configs.find do |config|
          config.name == "cleanup.policy"
        end.value
      end

      before { described_class.create(name, 1, 1, "cleanup.policy" => "compact") }

      it { expect(topics).to include(name) }
      it { expect(cleanup_policy).to eq("compact") }
    end

    context "when creating topic with a topic config given with and without braces" do
      let(:configs) do
        resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: name)

        Karafka::Admin::Configs.describe(resource).first.configs.to_h do |config|
          [config.name, config.value]
        end
      end

      before do
        described_class.create(
          name,
          1,
          1,
          { "cleanup.policy" => "compact" },
          "retention.ms" => "86400000"
        )
      end

      it { expect(configs["cleanup.policy"]).to eq("compact") }
      it { expect(configs["retention.ms"]).to eq("86400000") }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.create(null_name, 1, 1) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#delete and #cluster_info" do
    before do
      described_class.create(name, 2, 1)
      described_class.delete(name)
    end

    it { expect(topics).not_to include(name) }

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.delete(null_name) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#read" do
    subject(:reading) { described_class.read(name, partition, count, offset) }

    let(:partition) { 0 }
    let(:count) { 1 }
    let(:offset) { -1 }

    context "when trying to read non-existing topic" do
      it { expect { reading }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when trying to read non-existing partition" do
      let(:partition) { 1 }

      before { described_class.create(name, 1, 1) }

      it { expect { reading }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when trying to read empty topic" do
      before do
        described_class.create(name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { expect(reading.size).to eq(0) }
    end

    context "when trying to read more than in topic" do
      let(:count) { 100 }

      before do
        described_class.create(name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: name, payload: "1")
      end

      it { expect(reading.size).to eq(1) }
      it { expect(reading.first.offset).to eq(0) }
      it { expect(reading.first.raw_payload).to eq("1") }
    end

    context "when trying to read data from topic with only aborted transactions" do
      let(:count) { 100 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.transactional.transaction do
          PRODUCERS.transactional.produce_many_async(messages)
          raise(WaterDrop::AbortTransaction)
        end
      end

      it { expect(reading.size).to eq(0) }
    end

    context "when trying to read data from topic with only committed transactions" do
      let(:count) { 100 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.transactional.produce_many_sync(messages)
        # Give the transaction some time to finalize under load
        sleep(1)
      end

      it { expect(reading.size).to eq(10) }
      it { expect(reading.first.offset).to eq(0) }
      it { expect(reading.first.raw_payload).to eq("0") }
    end

    context "when trying to read data from topic with messages and aborted transactions" do
      let(:count) { 100 }

      before do
        described_class.create(name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: name, payload: "-1")

        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.transactional.transaction do
          PRODUCERS.transactional.produce_many_async(messages)
          raise(WaterDrop::AbortTransaction)
        end
      end

      it { expect(reading.size).to eq(1) }
      it { expect(reading.first.offset).to eq(0) }
      it { expect(reading.first.raw_payload).to eq("-1") }
    end

    context "when trying to read less than in topic" do
      let(:count) { 5 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(5) }
      it { expect(reading.first.offset).to eq(5) }
      it { expect(reading.last.offset).to eq(9) }
      it { expect(reading.first.raw_payload).to eq("5") }
      it { expect(reading.last.raw_payload).to eq("9") }
    end

    context "when trying to read from a non-existing offset" do
      let(:count) { 5 }
      let(:offset) { 100 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(0) }
    end

    context "when trying to get too much data from a custom offset" do
      let(:count) { 1_000 }
      let(:offset) { 3 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(7) }
      it { expect(reading.last.offset).to eq(9) }
      it { expect(reading.first.offset).to eq(3) }
    end

    context "when trying to get some data with a custom offset" do
      let(:count) { 3 }
      let(:offset) { 3 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(3) }
      it { expect(reading.last.offset).to eq(5) }
      it { expect(reading.first.offset).to eq(3) }
    end

    context "when trying to read from topic that is part of the routing" do
      let(:created_custom_deserializer) { ->(msg) { msg } }
      let(:count) { 1 }

      before do
        custom_deserializer = created_custom_deserializer
        defined_topic_name = name

        Karafka::App.config.internal.routing.builder.clear

        Karafka::App.config.internal.routing.builder.draw do
          topic defined_topic_name do
            consumer Class.new(Karafka::BaseConsumer)
            deserializer custom_deserializer
          end
        end

        described_class.create(name, 1, 1)
        messages = Array.new(1) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it "expect to assign proper deserializer to messages" do
        expect(reading.first.deserializers.payload).to eq(created_custom_deserializer)
      end

      it "expect to user proper routes topic assigned to messages" do
        expect(reading.first.topic).to eq(name)
      end
    end

    context "when trying to read empty topic from the future" do
      let(:offset) { Time.now + 60 }

      before do
        described_class.create(name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { expect(reading.size).to eq(0) }
    end

    context "when trying to read topic with data from the future" do
      let(:offset) { Time.now + 60 }

      before do
        described_class.create(name, 1, 1)

        PRODUCERS.regular.produce_sync(topic: name, payload: "1")
      end

      # No message exists at or after the requested time, so nothing matches - the existing
      # (older) messages must not be returned as if they did
      it { expect(reading.size).to eq(0) }
    end

    context "when reading from far in the past" do
      let(:count) { 10 }
      let(:offset) { Time.now - (60 * 5) }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(20) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(10) }
      it { expect(reading.last.offset).to eq(9) }
      it { expect(reading.first.offset).to eq(0) }
    end

    context "when reading from far in the past on a higher partition" do
      let(:count) { 10 }
      let(:offset) { Time.now - (60 * 5) }
      let(:partition) { 5 }

      before do
        described_class.create(name, partition + 1, 1)
        messages = Array.new(20) { |i| { topic: name, payload: i.to_s, partition: partition } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(10) }
      it { expect(reading.last.offset).to eq(9) }
      it { expect(reading.first.offset).to eq(0) }
      it { expect(reading.first.partition).to eq(partition) }
    end

    context "when reading from far in the past and trying to read more than present" do
      let(:count) { 1_000 }
      let(:offset) { Time.now - (60 * 5) }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(10) }
      it { expect(reading.last.offset).to eq(9) }
      it { expect(reading.first.offset).to eq(0) }
    end

    context "when reading from a negative offset to read few messages" do
      let(:count) { 2 }
      let(:offset) { -2 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(20) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(2) }
      it { expect(reading.last.offset).to eq(18) }
      it { expect(reading.first.offset).to eq(17) }
    end

    context "when reading from a too low negative offset to read few messages" do
      let(:count) { 2 }
      let(:offset) { -10_000 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(20) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(2) }
      it { expect(reading.last.offset).to eq(1) }
      it { expect(reading.first.offset).to eq(0) }
    end

    # This may be a bit counter-intuitive in the first place.
    # We move the offset by -2 + 1 plus the requested count so we move it by 102 from high
    # watermark offset
    context "when reading from a negative offset to read a lot but not enough data" do
      let(:count) { 100 }
      let(:offset) { -2 }

      before do
        described_class.create(name, 1, 1)
        messages = Array.new(20) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(reading.size).to eq(20) }
      it { expect(reading.last.offset).to eq(19) }
      it { expect(reading.first.offset).to eq(0) }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_consumer)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.read(null_name, 0, 1) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_consumer)
      end
    end
  end

  describe "#create_partitions and #cluster_info" do
    context "when scaling a topic that does not exist" do
      it do
        expect { described_class.create_partitions(SecureRandom.uuid, 2) }
          .to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when trying to downscale partitions" do
      before { described_class.create(name, 2, 1) }

      it do
        expect { described_class.create_partitions(name, 1) }
          .to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when trying to match existing partitions" do
      before { described_class.create(name, 2, 1) }

      it do
        expect { described_class.create_partitions(name, 2) }
          .to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when trying to upscale partitions" do
      let(:details) { Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == name } }

      before do
        described_class.create(name, 2, 1)
        described_class.create_partitions(name, 7)
      end

      it "expect to create them" do
        expect(details[:partition_count]).to eq(7)
      end
    end

    context "when only validating the partitions upscale" do
      let(:details) { Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == name } }

      before do
        described_class.create(name, 2, 1)
        described_class.create_partitions(name, 7, validate_only: true)
      end

      it "expect not to create them" do
        expect(details[:partition_count]).to eq(2)
      end
    end

    context "when only validating the partitions downscale" do
      before { described_class.create(name, 2, 1) }

      it do
        expect { described_class.create_partitions(name, 1, validate_only: true) }
          .to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when upscaling partitions with the admin timeouts" do
      let(:rdkafka_calls) { [] }
      let(:details) { Karafka::Admin.cluster_info.topics.find { |tp| tp[:topic_name] == name } }

      before do
        described_class.create(name, 2, 1)

        allow_any_instance_of(Rdkafka::Admin)
          .to receive(:create_partitions)
          .and_wrap_original do |original, *args, **kwargs|
            rdkafka_calls << [args, kwargs]
            original.call(*args, **kwargs)
          end

        described_class.create_partitions(
          name,
          3,
          operation_timeout_ms: 10_000,
          request_timeout_ms: 15_000
        )
      end

      it { expect(details[:partition_count]).to eq(3) }

      it "expect to pass them to rdkafka" do
        expect(rdkafka_calls).to eq(
          [
            [
              [name, 3],
              { validate_only: false, operation_timeout_ms: 10_000, request_timeout_ms: 15_000 }
            ]
          ]
        )
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.create_partitions(null_name, 2) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#info" do
    context "when given topic does not exist" do
      it { expect { described_class.info(name) }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when given topic exists" do
      before { described_class.create(name, 2, 1) }

      it do
        info = described_class.info(name)
        expect(info[:partition_count]).to eq(2)
        expect(info[:topic_name]).to eq(name)
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.info(null_name) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#describe" do
    subject(:topic) { described_class.describe(name).first }

    context "when given topic does not exist" do
      it "returns it with the error instead of raising" do
        expect(topic[:name]).to eq(name)
        expect(topic[:topic_id]).to be_nil
        expect(topic[:partitions]).to eq([])
        expect(topic[:error].code).to eq(:unknown_topic_or_part)
      end
    end

    context "when given topic exists" do
      before { described_class.create(name, 2, 1) }

      it "returns its topic id and partitions with leaders and replicas" do
        expect(topic[:error]).to be_nil
        expect(topic[:topic_id]).to be_a(String)
        expect(topic[:internal]).to be(false)
        expect(topic[:partitions].map { |partition| partition[:partition] }).to eq([0, 1])
        expect(topic[:partitions].first[:leader]).to include(:id, :host, :port, :rack)
        expect(topic[:partitions].first[:replicas].size).to eq(1)
        expect(topic[:authorized_operations]).to be_nil
      end
    end

    context "when authorized operations are requested" do
      subject(:topic) do
        described_class.describe(name, include_authorized_operations: true).first
      end

      before { described_class.create(name, 1, 1) }

      it "returns them as symbols" do
        expect(topic[:authorized_operations]).to include(:read, :write)
        expect(topic[:authorized_operations]).to all(be_a(Symbol))
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.describe(name, null_name) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#describe with multiple topics" do
    subject(:described) { described_class.describe(*topic_names) }

    let(:missing_name) { generate_topic_name }
    let(:topic_names) { [missing_name, name] }

    before { described_class.create(name, 1, 1) }

    it "describes existing topics even when one of them does not exist" do
      expect(described.map { |topic| topic[:name] }).to eq(topic_names)
      expect(described.first[:error].code).to eq(:unknown_topic_or_part)
      expect(described.last[:error]).to be_nil
      expect(described.last[:partitions].size).to eq(1)
    end

    context "when the same topic is requested more than once" do
      let(:topic_names) { [name, name] }

      it "returns one entry per requested name" do
        expect(described.map { |topic| topic[:name] }).to eq([name, name])
        expect(described.map { |topic| topic[:error] }).to eq([nil, nil])
      end
    end

    context "when no topics are requested" do
      let(:topic_names) { [] }

      it { expect(described).to eq([]) }
    end

    context "when the topics are given as an array" do
      subject(:described) { described_class.describe(topic_names) }

      it { expect(described.map { |topic| topic[:name] }).to eq(topic_names) }
    end
  end

  describe "#read_partition_offsets" do
    subject(:result) do
      described_class.read_partition_offsets({ name => [{ partition: 0, offset: :earliest }] })
    end

    context "when topic does not exist" do
      it { expect { result }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when topic exists and is empty" do
      before do
        described_class.create(name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Reading partition offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { expect(result).to be_an(Array) }
      it { expect(result.size).to eq(1) }
      it { expect(result.first[:topic]).to eq(name) }
      it { expect(result.first[:partition]).to eq(0) }
      it { expect(result.first[:offset]).to eq(0) }
    end

    context "when topic exists and has messages" do
      before do
        described_class.create(name, 1, 1)
        PRODUCERS.regular.produce_many_sync(Array.new(5) { { topic: name, payload: "x" } })
      end

      context "with :earliest" do
        subject(:result) do
          described_class.read_partition_offsets({ name => [{ partition: 0, offset: :earliest }] })
        end

        it { expect(result.first[:offset]).to eq(0) }
      end

      context "with :latest" do
        subject(:result) do
          described_class.read_partition_offsets({ name => [{ partition: 0, offset: :latest }] })
        end

        it { expect(result.first[:offset]).to eq(5) }
      end

      context "with multiple partitions in one call" do
        let(:name2) { generate_topic_name }

        before do
          described_class.create(name2, 1, 1)
          PRODUCERS.regular.produce_many_sync(Array.new(3) { { topic: name2, payload: "x" } })
        end

        subject(:result) do
          described_class.read_partition_offsets(
            { name => [{ partition: 0, offset: :latest }],
              name2 => [{ partition: 0, offset: :latest }] }
          )
        end

        it { expect(result.size).to eq(2) }
        it { expect(result.find { |r| r[:topic] == name }[:offset]).to eq(5) }
        it { expect(result.find { |r| r[:topic] == name2 }[:offset]).to eq(3) }
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.read_partition_offsets({ null_name => [{ partition: 0, offset: :latest }] }) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#delete_records" do
    subject(:result) do
      described_class.delete_records({ name => [{ partition: 0, offset: offset }] })
    end

    let(:offset) { 3 }

    context "when topic does not exist" do
      it { expect { result }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when topic exists and has messages" do
      before do
        described_class.create(name, 2, 1)
        PRODUCERS.regular.produce_many_sync(
          Array.new(5) { { topic: name, payload: "x", partition: 0 } }
        )
      end

      it { expect(result).to eq([{ topic: name, partition: 0, offset: 3 }]) }

      it "moves the low watermark and keeps the messages from the offset onwards" do
        result

        expect(described_class.read_watermark_offsets(name, 0)).to eq([3, 5])
        expect(described_class.read(name, 0, 10, 0).map(&:offset)).to eq([3, 4])
      end

      context "with :end" do
        let(:offset) { :end }

        it { expect(result).to eq([{ topic: name, partition: 0, offset: 5 }]) }
      end

      context "with offset above the high watermark" do
        let(:offset) { 100 }

        it "raises and keeps the messages" do
          expect { result }.to raise_error(Rdkafka::RdkafkaError) do |error|
            expect(error.code).to eq(:offset_out_of_range)
          end

          expect(described_class.read_watermark_offsets(name, 0)).to eq([0, 5])
        end
      end

      context "with a partition that does not exist" do
        subject(:result) do
          described_class.delete_records({ name => [{ partition: 5, offset: 1 }] })
        end

        it { expect { result }.to raise_error(Rdkafka::RdkafkaError) }
      end

      context "with multiple partitions in one call" do
        subject(:result) do
          described_class.delete_records(
            { name => [{ partition: 0, offset: 2 }, { partition: 1, offset: :end }] }
          )
        end

        it { expect(result.size).to eq(2) }
        it { expect(result.find { |r| r[:partition] == 0 }[:offset]).to eq(2) }
        it { expect(result.find { |r| r[:partition] == 1 }[:offset]).to eq(0) }
      end

      context "with multiple partitions in one call and one of them failing" do
        subject(:result) do
          described_class.delete_records(
            { name => [{ partition: 0, offset: 3 }, { partition: 1, offset: 100 }] }
          )
        end

        it "raises naming the failed partition and still deletes from the other one" do
          expect { result }.to raise_error(Rdkafka::RdkafkaTopicPartitionListError) do |error|
            expect(error.code).to eq(:offset_out_of_range)
            expect(error.message).to include("partition 1 of '#{name}'")

            partitions = error.topic_partition_list.to_h.fetch(name)
            expect(partitions.find { |p| p.partition == 0 }.offset).to eq(3)
            expect(partitions.find { |p| p.partition == 0 }.err)
              .to eq(Rdkafka::Bindings::RD_KAFKA_RESP_ERR_NO_ERROR)
            expect(Rdkafka::RdkafkaError.new(partitions.find { |p| p.partition == 1 }.err).code)
              .to eq(:offset_out_of_range)
          end

          expect(described_class.read_watermark_offsets(name, 0)).to eq([3, 5])
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.delete_records(null_name => [{ partition: 0, offset: 1 }]) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#read_watermark_offsets" do
    subject(:offsets) { described_class.read_watermark_offsets(name, partition) }

    let(:partition) { 0 }

    context "when trying to read non-existing topic" do
      it { expect { offsets }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when trying to read non-existing partition" do
      let(:partition) { 1 }

      before { described_class.create(name, 1, 1) }

      it { expect { offsets }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when getting watermarks from an empty partition" do
      before do
        described_class.create(name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Querying watermark offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it { expect(offsets.first).to eq(0) }
      it { expect(offsets.last).to eq(0) }
    end

    context "when getting watermarks from partition with data (not compacted)" do
      before do
        described_class.create(name, 1, 1)
        messages = Array.new(10) { |i| { topic: name, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages)
      end

      it { expect(offsets.first).to eq(0) }
      it { expect(offsets.last).to eq(10) }
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.read_watermark_offsets(null_name, 0) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end

  describe "#read_watermark_offsets with hash argument" do
    subject(:offsets) { described_class.read_watermark_offsets(topics_with_partitions) }

    let(:name2) { generate_topic_name }

    context "when querying single topic with single partition" do
      let(:topics_with_partitions) { { name => [0] } }

      before do
        described_class.create(name, 1, 1)

        # No messages are produced here, so nothing blocks until the new partition has a leader.
        # Querying watermark offsets right away can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it "expect to return correct structure" do
        expect(offsets).to eq({ name => { 0 => [0, 0] } })
      end
    end

    context "when querying single topic with multiple partitions" do
      let(:topics_with_partitions) { { name => [0, 1, 2] } }

      before do
        described_class.create(name, 3, 1)
        PRODUCERS.regular.produce_sync(topic: name, payload: "test", partition: 1)

        # The produce above only warms up partition 1's leader; partitions 0 and 2 are queried
        # while still empty and can race leader election (not_leader_for_partition).
        wait_if_needed
      end

      it "expect to return correct structure for all partitions" do
        result = offsets
        expect(result[name][0]).to eq([0, 0])
        expect(result[name][1]).to eq([0, 1])
        expect(result[name][2]).to eq([0, 0])
      end
    end

    context "when querying multiple topics with multiple partitions" do
      let(:topics_with_partitions) { { name => [0, 1], name2 => [0] } }

      before do
        described_class.create(name, 2, 1)
        described_class.create(name2, 1, 1)

        messages1 = Array.new(5) { |i| { topic: name, payload: i.to_s, partition: 0 } }
        messages2 = Array.new(3) { |i| { topic: name, payload: i.to_s, partition: 1 } }
        messages3 = Array.new(10) { |i| { topic: name2, payload: i.to_s } }

        PRODUCERS.regular.produce_many_sync(messages1)
        PRODUCERS.regular.produce_many_sync(messages2)
        PRODUCERS.regular.produce_many_sync(messages3)
      end

      it "expect to return correct structure for all topics and partitions" do
        result = offsets
        expect(result[name][0]).to eq([0, 5])
        expect(result[name][1]).to eq([0, 3])
        expect(result[name2][0]).to eq([0, 10])
      end
    end

    context "when querying non-existing topic" do
      let(:topics_with_partitions) { { "non-existing" => [0] } }

      it { expect { offsets }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when querying non-existing partition" do
      let(:topics_with_partitions) { { name => [999] } }

      before { described_class.create(name, 1, 1) }

      it { expect { offsets }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when querying empty topics" do
      let(:topics_with_partitions) { { name => [0, 1], name2 => [0, 1, 2] } }

      before do
        described_class.create(name, 2, 1)
        described_class.create(name2, 3, 1)

        # Unlike the sibling contexts, this one produces no messages, so there is no produce_sync
        # to block until the freshly-created partitions have a leader. Querying watermark offsets
        # immediately can race leader election and raise `not_leader_for_partition` under load.
        wait_if_needed
      end

      it "expect to return correct structure with zero offsets" do
        result = offsets
        expect(result[name][0]).to eq([0, 0])
        expect(result[name][1]).to eq([0, 0])
        expect(result[name2][0]).to eq([0, 0])
        expect(result[name2][1]).to eq([0, 0])
        expect(result[name2][2]).to eq([0, 0])
      end
    end

    context "when a topic name has a null byte" do
      let(:null_name) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect to raise without calling Kafka" do
        expect { described_class.read_watermark_offsets({ null_name => [0] }) }
          .to raise_error(Karafka::Errors::InvalidConfigurationError)

        expect(instance).not_to have_received(:with_admin)
      end
    end
  end
end
