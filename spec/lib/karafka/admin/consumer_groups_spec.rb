# frozen_string_literal: true

RSpec.describe Karafka::Admin::ConsumerGroups do
  subject(:admin_consumer_groups) { described_class }

  let(:name) { generate_topic_name }
  let(:name2) { generate_topic_name }

  describe "#seek" do
    subject(:seeking) { described_class.seek(cg_id, map) }

    let(:cg_id) { SecureRandom.uuid }
    let(:topic) { name }
    let(:partition) { 0 }
    let(:offset) { 0 }
    let(:map) { { topic => { partition => offset } } }

    before { Karafka::Admin::Topics.create(topic, 1, 1) }

    context "when given consumer group does not exist" do
      it "expect not to throw error and operate" do
        expect(seeking).to be(true)
      end
    end

    context "when the consumer group id has a null byte" do
      let(:cg_id) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "raises without committing any offsets" do
        expect { seeking }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(instance).not_to have_received(:with_admin)
      end
    end

    context "when a topic name has a null byte" do
      let(:offset) { 5 }
      let(:map) { { "#{topic}\0x" => { partition => offset } } }

      it "raises and keeps the committed offsets" do
        expect { seeking }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(described_class.read_committed_offsets(cg_id)).to eq(cg_id => {})
      end
    end

    context "when seeking to an unknown target" do
      let(:offset) { "earliestt" }

      it { expect { seeking }.to raise_error(TypeError) }
    end

    context "when seeking to a Float offset" do
      let(:offset) { 5.0 }

      before { PRODUCERS.regular.produce_many_sync(Array.new(10) { { topic: topic, payload: "1" } }) }

      it "expect to change the offset to it" do
        seeking

        expect(described_class.read_lags_with_offsets({ cg_id => [topic] })).to eq(
          cg_id => { topic => { 0 => { offset: 5, lag: 5 } } }
        )
      end
    end

    context "when using the topic level map" do
      let(:map) { { topic => offset } }

      it "expect not to throw error and operate" do
        expect { seeking }.not_to raise_error
      end
    end

    context "when using the topic level map with time reference on empty topic" do
      let(:offset) { Time.now - 60 }
      let(:map) { { topic => offset } }

      it "expect not to throw error and operate" do
        expect { seeking }.not_to raise_error
      end
    end

    context "when there is nothing to seek" do
      let(:map) { {} }

      it { expect(seeking).to be(true) }
    end

    context "when seeking to a negative offset" do
      let(:offset) { -1 }

      it "expect to skip it" do
        seeking

        expect(described_class.read_lags_with_offsets({ cg_id => [topic] })).to eq(
          cg_id => { topic => { 0 => { offset: -1, lag: -1 } } }
        )
      end
    end

    context "when altering the offsets" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::AlterConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(25) }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:alter_consumer_group_offsets).and_return(handle)
      end

      context "when seeking to a time" do
        let(:offset) { Time.now - 60 }
        let(:list_handle) { instance_double(Rdkafka::Admin::ListOffsetsHandle) }
        let(:report) { instance_double(Rdkafka::Admin::ListOffsetsReport) }

        before do
          allow(admin).to receive(:list_offsets).and_return(list_handle)
          allow(list_handle).to receive(:wait).and_return(report)
          allow(report).to receive(:offsets).and_return([{ topic: topic, partition: 0, offset: 2 }])
          allow(handle).to receive(:wait)
        end

        it "expect to resolve it with the configured isolation level" do
          seeking

          expect(admin)
            .to have_received(:list_offsets)
            .with(anything, isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED)
        end
      end

      context "when the consumer group has active members" do
        before { allow(handle).to receive(:wait).and_raise(error) }

        it "expect to raise a consumer group not empty error" do
          expect { seeking }.to raise_error(
            Karafka::Errors::ConsumerGroupNotEmptyError,
            /#{cg_id}/
          )
        end
      end

      context "when Kafka rejects the change with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        before { allow(handle).to receive(:wait).and_raise(error) }

        it { expect { seeking }.to raise_error(error) }
      end

      context "when the coordinator is not ready yet and then becomes ready" do
        let(:error) { Rdkafka::RdkafkaError.new(16) }

        before do
          allow(described_class).to receive(:retry_backoff).and_return(1)

          calls = 0
          allow(handle).to receive(:wait) do
            calls += 1
            raise(error) if calls == 1
          end
        end

        it "expect to retry the alter" do
          seeking

          expect(handle).to have_received(:wait).twice
        end
      end
    end

    context "when building the commit partition lists" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::AlterConsumerGroupOffsetsHandle) }
      let(:map) { { topic => { 0 => 0, 1 => 1, 2 => 2 } } }
      let(:reverse_bangs) { [0] }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:alter_consumer_group_offsets).and_return(handle)
        allow(handle).to receive(:wait)

        counter = reverse_bangs

        counting_array = Class.new(Array) do
          define_method(:reverse!) do
            counter[0] += 1
            super()
          end
        end

        tracking_hash = Class.new(Hash) do
          define_method(:[]=) do |key, value|
            super(key, value.is_a?(Array) ? counting_array.new(value) : value)
          end
        end

        tpl_class = Rdkafka::Consumer::TopicPartitionList
        allow(tpl_class).to receive(:new).and_wrap_original do |original|
          original.call(tracking_hash.new)
        end
      end

      it "deduplicates each topic partition list once and not once per each added partition" do
        seeking

        expect(reverse_bangs[0]).to eq(2)
      end

      context "when the references are time based" do
        let(:map) { { topic => { 0 => time, 1 => time, 2 => time } } }
        let(:time) { Time.now - 60 }
        let(:list_handle) { instance_double(Rdkafka::Admin::ListOffsetsHandle) }
        let(:report) { instance_double(Rdkafka::Admin::ListOffsetsReport) }

        before do
          allow(admin).to receive(:list_offsets).and_return(list_handle)
          allow(list_handle).to receive(:wait).and_return(report)
          allow(report).to receive(:offsets).and_return(
            [
              { topic: topic, partition: 0, offset: 1 },
              { topic: topic, partition: 1, offset: 2 },
              { topic: topic, partition: 2, offset: 3 }
            ]
          )
        end

        it "deduplicates each topic partition list once and not once per each resolved partition" do
          seeking

          expect(reverse_bangs[0]).to eq(4)
        end

        context "when the resolved offsets contain a duplicated partition" do
          let(:map) { { topic => { 0 => time, 1 => time } } }
          let(:altered) { [] }

          before do
            allow(report).to receive(:offsets).and_return(
              [
                { topic: topic, partition: 0, offset: 1 },
                { topic: topic, partition: 1, offset: 2 },
                { topic: topic, partition: 0, offset: 9 }
              ]
            )
            allow(admin).to receive(:alter_consumer_group_offsets) do |_group_id, tpl|
              altered << tpl
              handle
            end
          end

          it "keeps the newest offset of the duplicated partition at the end of the list" do
            seeking

            expect(altered.size).to eq(1)
            committed = altered.first.to_h[topic].map do |partition|
              [partition.partition, partition.offset]
            end
            expect(committed).to eq([[1, 2], [0, 9]])
          end
        end
      end
    end
  end

  describe "#copy" do
    subject(:copy) { described_class.copy(previous_name, new_name, topics) }

    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    context "when old name does not exist" do
      it "expect not to raise error because it will not have offsets for old cg" do
        expect(copy).to be(false)
      end
    end

    context "when old name exists but no topics to migrate are given" do
      let(:topics) { [] }

      it { expect { copy }.not_to raise_error }
      it { expect(copy).to be(false) }
    end

    context "when requested topics do not exist but CG does" do
      before do
        Karafka::Admin::Topics.create(name, 1, 1)
        described_class.seek(previous_name, name => { 0 => 10 })
      end

      it { expect { copy }.not_to raise_error }
      it { expect(copy).to be(false) }
    end

    %i[previous_name new_name].each do |id_name|
      context "when the #{id_name} has a null byte" do
        let(id_name) { "#{rand}\0x" }
        let(:instance) { described_class.new }

        before do
          allow(described_class).to receive(:new).and_return(instance)
          allow(instance).to receive(:read_lags_with_offsets)
        end

        it "raises before reading any offsets" do
          expect { copy }.to raise_error(Karafka::Errors::InvalidConfigurationError)
          expect(instance).not_to have_received(:read_lags_with_offsets)
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:topics) { ["#{rand}\0x"] }

      it "raises" do
        expect { copy }.to raise_error(Karafka::Errors::InvalidConfigurationError)
      end
    end
  end

  describe "#rename" do
    subject(:rename) { described_class.rename(previous_name, new_name, topics) }

    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    context "when old name does not exist" do
      it { expect(rename).to be(false) }
    end

    context "when old name exists but no topics to migrate are given" do
      let(:topics) { [] }

      it { expect { rename }.not_to raise_error }
    end

    context "when requested topics do not exist but CG does" do
      before do
        Karafka::Admin::Topics.create(name, 1, 1)
        described_class.seek(previous_name, name => { 0 => 10 })
      end

      it { expect { rename }.not_to raise_error }
      it { expect(rename).to be(false) }
    end

    context "when a consumer group id has a null byte" do
      let(:group_id) { SecureRandom.uuid }
      let(:topics) { [name] }
      let(:offsets) { described_class.read_committed_offsets(group_id) }

      before do
        Karafka::Admin::Topics.create(name, 1, 1)
        described_class.seek(group_id, name => { 0 => 10 })
      end

      context "when it is the new name" do
        let(:previous_name) { group_id }
        let(:new_name) { "#{SecureRandom.uuid}\0x" }

        it "raises and keeps the previous consumer group with its offsets" do
          expect { rename }.to raise_error(Karafka::Errors::InvalidConfigurationError)
          expect(offsets).to eq(group_id => { name => { 0 => 10 } })
        end
      end

      context "when it is the previous name" do
        let(:previous_name) { "#{group_id}\0x" }

        it "raises and keeps the consumer group named by its part before the null byte" do
          expect { rename }.to raise_error(Karafka::Errors::InvalidConfigurationError)
          expect(offsets).to eq(group_id => { name => { 0 => 10 } })
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:topics) { ["#{rand}\0x"] }

      it "raises" do
        expect { rename }.to raise_error(Karafka::Errors::InvalidConfigurationError)
      end
    end

    context "when the previous consumer group has active members" do
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:describe).with(previous_name).and_return([{ members: [{}] }])
        allow(instance).to receive(:copy)
      end

      it "expect to raise a consumer group not empty error without copying" do
        expect { rename }.to raise_error(Karafka::Errors::ConsumerGroupNotEmptyError, previous_name)
        expect(instance).not_to have_received(:copy)
      end

      context "when the previous consumer group should not be deleted" do
        subject(:rename) do
          described_class.rename(previous_name, new_name, topics, delete_previous: false)
        end

        it "expect to raise a consumer group not empty error without copying" do
          expect { rename }.to raise_error(Karafka::Errors::ConsumerGroupNotEmptyError, previous_name)
          expect(instance).not_to have_received(:copy)
        end
      end
    end
  end

  describe "#delete" do
    subject(:deletion) { described_class.delete(cg_id) }

    context "when requested consumer group does not exist" do
      let(:cg_id) { SecureRandom.uuid }

      it do
        expect { deletion }.to raise_error(Rdkafka::RdkafkaError)
      end
    end

    context "when the consumer group id has a null byte" do
      let(:cg_id) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "raises without deleting any consumer group" do
        expect { deletion }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(instance).not_to have_received(:with_admin)
      end
    end

    context "when Kafka rejects the deletion" do
      let(:cg_id) { SecureRandom.uuid }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DeleteGroupsHandle) }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:delete_group).and_return(handle)
        allow(handle).to receive(:wait).and_raise(error)
      end

      context "when the consumer group has active members" do
        let(:error) { Rdkafka::RdkafkaError.new(68) }

        it "expect to raise a consumer group not empty error" do
          expect { deletion }.to raise_error(Karafka::Errors::ConsumerGroupNotEmptyError, cg_id)
        end
      end

      context "when it fails with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        it { expect { deletion }.to raise_error(error) }
      end
    end

    # The case where given consumer group exists we check in the integrations, because it is
    # much easier to test with integrations on created consumer group
  end

  describe "#delete_offsets" do
    subject(:deletion) { described_class.delete_offsets(cg_id, topics) }

    let(:cg_id) { SecureRandom.uuid }
    let(:offsets) { described_class.read_lags_with_offsets({ cg_id => [name, name2] })[cg_id] }

    before do
      Karafka::Admin::Topics.create(name, 2, 1)
      Karafka::Admin::Topics.create(name2, 1, 1)
      described_class.seek(cg_id, { name => { 0 => 1, 1 => 2 }, name2 => { 0 => 3 } })
    end

    context "when deleting offsets of all the partitions of a topic" do
      let(:topics) { [name] }

      it "expect to delete them and keep offsets of other topics" do
        expect(deletion).to be(true)
        expect(offsets[name].transform_values { |details| details[:offset] }).to eq(0 => -1, 1 => -1)
        expect(offsets[name2][0][:offset]).to eq(3)
      end
    end

    context "when deleting offsets of selected partitions of a topic" do
      let(:topics) { { name => [1] } }

      it "expect to delete only them" do
        expect(deletion).to be(true)
        expect(offsets[name].transform_values { |details| details[:offset] }).to eq(0 => 1, 1 => -1)
        expect(offsets[name2][0][:offset]).to eq(3)
      end
    end

    context "when no topics are given" do
      let(:topics) { [] }
      let(:instance) { described_class.new }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin)
      end

      it "expect not to call Kafka" do
        expect(deletion).to be(true)
        expect(instance).not_to have_received(:with_admin)
      end
    end

    context "when the consumer group id has a null byte" do
      subject(:deletion) { described_class.delete_offsets("#{cg_id}\0x", { name => [0] }) }

      it "raises and keeps the offsets of the consumer group named by its part before it" do
        expect { deletion }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(offsets[name].transform_values { |details| details[:offset] }).to eq(0 => 1, 1 => 2)
      end
    end

    context "when a topic name has a null byte" do
      subject(:deletion) { described_class.delete_offsets(cg_id, ["#{name}\0x"]) }

      it "raises and keeps the offsets of the requested topics" do
        expect { deletion }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(offsets[name].transform_values { |details| details[:offset] }).to eq(0 => 1, 1 => 2)
      end
    end

    context "when a topic name has a null byte in the hash form" do
      subject(:deletion) { described_class.delete_offsets(cg_id, { "#{name}\0x" => [0] }) }

      it "raises and keeps the offsets of the requested topics" do
        expect { deletion }.to raise_error(Karafka::Errors::InvalidConfigurationError)
        expect(offsets[name].transform_values { |details| details[:offset] }).to eq(0 => 1, 1 => 2)
      end
    end

    context "when requested consumer group does not exist" do
      subject(:deletion) { described_class.delete_offsets(SecureRandom.uuid, [name]) }

      it { expect { deletion }.to raise_error(Rdkafka::RdkafkaError) }
    end

    context "when Kafka rejects the deletion" do
      let(:topics) { { name => [0, 1] } }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::DeleteConsumerGroupOffsetsHandle) }
      let(:report) { instance_double(Rdkafka::Admin::DeleteConsumerGroupOffsetsReport) }
      let(:partitions) { [] }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:delete_consumer_group_offsets).and_return(handle)
        allow(report).to receive(:partitions).and_return(partitions)
        allow(handle).to receive(:wait).with(hash_including(raise_response_error: false)).and_return(report)
      end

      context "when the consumer group is subscribed to some of the topics" do
        let(:subscribed) { Rdkafka::RdkafkaError.new(86) }
        let(:partitions) do
          [
            { topic: name, partition: 0, offset: -1, error: subscribed },
            { topic: name, partition: 1, offset: -1, error: subscribed },
            { topic: name2, partition: 0, offset: -1, error: nil }
          ]
        end

        it "expect to raise an error naming every rejected partition only" do
          expect { deletion }.to raise_error(
            Karafka::Errors::ConsumerGroupSubscribedToTopicError,
            "#{cg_id}: #{name}#0, #{name}#1"
          )
        end
      end

      context "when a partition is rejected with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(3) }
        let(:partitions) { [{ topic: name, partition: 9, offset: -1, error: error }] }

        before { allow(handle).to receive(:wait).with(max_wait_timeout_ms: anything).and_raise(error) }

        it "expect to raise the rdkafka error, not the subscribed one" do
          expect { deletion }.to raise_error do |raised|
            expect(raised).to be(error)
            expect(raised.code).to eq(:unknown_topic_or_part)
          end
        end
      end

      context "when Kafka rejects it with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        before { allow(handle).to receive(:wait).with(max_wait_timeout_ms: anything).and_raise(error) }

        it { expect { deletion }.to raise_error(error) }
      end

      context "when the coordinator is not ready yet and then becomes ready" do
        let(:error) { Rdkafka::RdkafkaError.new(16) }

        before do
          allow(described_class).to receive(:retry_backoff).and_return(1)

          calls = 0
          allow(handle).to receive(:wait).with(max_wait_timeout_ms: anything) do
            calls += 1
            raise(error) if calls == 1
          end
        end

        it "expect to retry the deletion" do
          expect(deletion).to be(true)
          expect(admin).to have_received(:delete_consumer_group_offsets).twice
        end
      end
    end
  end

  describe "#read_lags_with_offsets" do
    subject(:results) { described_class.read_lags_with_offsets(cgs_t) }

    context "when we query for a non-existent topic with a non-existing CG" do
      let(:cgs_t) { { "doesnotexist" => ["doesnotexisttopic"] } }

      it { expect(results).to eq("doesnotexist" => { "doesnotexisttopic" => {} }) }
    end

    context "when a consumer group id has a null byte" do
      let(:cgs_t) { { "doesnotexist" => [name], "doesnotexist\0x" => [name] } }

      it { expect { results }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
    end

    context "when a topic name has a null byte" do
      let(:cgs_t) { { "doesnotexist" => ["doesnotexisttopic\0x"] } }

      it { expect { results }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
    end

    context "when querying existing topic with a CG that never consumed it" do
      before do
        Karafka::Admin::Topics.create(name, 1, 1)
        PRODUCERS.regular.produce_sync(topic: name, payload: "1")
      end

      let(:cgs_t) { { "doesnotexist" => [name] } }

      it { expect(results).to eq("doesnotexist" => { name => { 0 => { lag: -1, offset: -1 } } }) }
    end

    context "when querying existing topic with a CG that consumed it" do
      before do
        Karafka::Admin::Topics.create(name, 2, 1)
        3.times { PRODUCERS.regular.produce_sync(topic: name, payload: "1", partition: 0) }
        described_class.seek(cg_id, name => { 0 => 1 })
      end

      let(:cg_id) { SecureRandom.uuid }
      let(:cgs_t) { { cg_id => [name] } }

      it "expect to return committed offsets and lags" do
        expect(results).to eq(
          cg_id => { name => { 0 => { offset: 1, lag: 2 }, 1 => { offset: -1, lag: -1 } } }
        )
      end
    end

    context "when the committed offsets are not stable yet and then become stable" do
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:cgs_t) { { "group" => [name] } }
      let(:error) { Rdkafka::RdkafkaError.new(88) }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupOffsetsReport,
          partitions: [{ topic: name, partition: 0, offset: nil, metadata: nil, error: nil }]
        )
      end

      before do
        allow(described_class).to receive_messages(new: instance, retry_backoff: 1)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive_messages(
          metadata: instance_double(
            Rdkafka::Metadata,
            topics: [{ topic_name: name, partition_count: 1 }]
          ),
          list_consumer_group_offsets: handle
        )

        calls = 0
        allow(handle).to receive(:wait) do
          calls += 1
          raise(error) if calls == 1

          report
        end
      end

      it "expect to retry and ask for stable offsets" do
        expect(results).to eq("group" => { name => { 0 => { offset: -1, lag: -1 } } })
        expect(handle).to have_received(:wait).twice
        expect(admin)
          .to have_received(:list_consumer_group_offsets)
          .with("group", topic_partition_list: anything, require_stable_offsets: true)
          .twice
      end
    end

    context "when running on an external client" do
      subject(:results) do
        described_class
          .new(external_client: external_client)
          .read_lags_with_offsets(cgs_t)
      end

      before do
        Karafka::Admin::Topics.create(name, 1, 1)
        PRODUCERS.regular.produce_sync(topic: name, payload: "1")
        allow(external_client).to receive(:committed).and_call_original
      end

      after { external_client.close }

      let(:external_client) do
        Rdkafka::Config.new(
          Karafka::App.config.kafka.merge("group.id": "doesnotexist")
        ).consumer
      end

      let(:cgs_t) { { "doesnotexist" => [name] } }

      it "expect to read via the admin API and leave the external client untouched and open" do
        expect(results).to eq("doesnotexist" => { name => { 0 => { lag: -1, offset: -1 } } })
        expect(external_client).not_to have_received(:committed)
        expect(external_client.closed?).to be(false)
      end
    end
  end

  describe "#read_committed_offsets" do
    subject(:results) { described_class.read_committed_offsets(*group_ids) }

    let(:cg_id) { SecureRandom.uuid }
    let(:cg_id2) { SecureRandom.uuid }

    context "when no consumer groups are requested" do
      let(:group_ids) { [] }

      it { expect(results).to eq({}) }
    end

    context "when a consumer group has no committed offsets" do
      let(:group_ids) { [cg_id] }

      it { expect(results).to eq(cg_id => {}) }
    end

    context "when a consumer group id has a null byte" do
      let(:group_ids) { [cg_id, "#{cg_id}\0x"] }

      it { expect { results }.to raise_error(Karafka::Errors::InvalidConfigurationError) }
    end

    context "when several consumer groups committed offsets" do
      before do
        Karafka::Admin::Topics.create(name, 3, 1)
        Karafka::Admin::Topics.create(name2, 1, 1)
        3.times { PRODUCERS.regular.produce_sync(topic: name, payload: "1", partition: 0) }
        2.times { PRODUCERS.regular.produce_sync(topic: name, payload: "1", partition: 2) }
        PRODUCERS.regular.produce_sync(topic: name2, payload: "1")
        described_class.seek(cg_id, name => { 0 => 3, 2 => 1 }, name2 => { 0 => 1 })
        described_class.seek(cg_id2, name => { 2 => 2 })
      end

      let(:group_ids) { [cg_id2, "never-consumed-#{cg_id}", cg_id] }

      it "returns only committed partitions of each of them in the requested order" do
        expect(results).to eq(
          cg_id2 => { name => { 2 => 2 } },
          "never-consumed-#{cg_id}" => {},
          cg_id => { name => { 0 => 3, 2 => 1 }, name2 => { 0 => 1 } }
        )
        expect(results.keys).to eq(group_ids)
      end
    end

    context "when the consumer groups are requested as an array" do
      subject(:results) { described_class.read_committed_offsets(group_ids) }

      let(:group_ids) { [cg_id, cg_id2] }

      it { expect(results).to eq(cg_id => {}, cg_id2 => {}) }
    end

    context "when a coordinator is not ready yet and then becomes ready" do
      let(:group_ids) { [cg_id, cg_id2] }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(14) }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupOffsetsReport,
          partitions: [
            { topic: name, partition: 0, offset: 5, metadata: nil, error: nil },
            { topic: name, partition: 1, offset: nil, metadata: nil, error: nil }
          ]
        )
      end

      before do
        allow(described_class).to receive_messages(new: instance, retry_backoff: 1)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:list_consumer_group_offsets).and_return(handle)

        calls = 0
        allow(handle).to receive(:wait) do
          calls += 1
          raise(error) if calls == 1

          report
        end
      end

      it "retries and asks for stable offsets without a partition list" do
        expect(results).to eq(cg_id => { name => { 0 => 5 } }, cg_id2 => { name => { 0 => 5 } })
        expect(handle).to have_received(:wait).exactly(3).times
        expect(admin)
          .to have_received(:list_consumer_group_offsets)
          .with(cg_id, require_stable_offsets: true)
          .twice
        expect(admin)
          .to have_received(:list_consumer_group_offsets)
          .with(cg_id2, require_stable_offsets: true)
          .once
        expect(instance).to have_received(:with_admin).once
      end
    end

    context "when the committed offsets are not stable yet and then become stable" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(88) }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupOffsetsReport,
          partitions: [{ topic: name, partition: 0, offset: 7, metadata: nil, error: nil }]
        )
      end

      before do
        allow(described_class).to receive_messages(new: instance, retry_backoff: 1)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:list_consumer_group_offsets).and_return(handle)

        calls = 0
        allow(handle).to receive(:wait) do
          calls += 1
          raise(error) if calls == 1

          report
        end
      end

      it "retries and asks for stable offsets" do
        expect(results).to eq(cg_id => { name => { 0 => 7 } })
        expect(handle).to have_received(:wait).twice
        expect(admin)
          .to have_received(:list_consumer_group_offsets)
          .with(cg_id, require_stable_offsets: true)
          .twice
      end
    end

    context "when the isolation level is read_uncommitted" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:handle) { instance_double(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupOffsetsReport,
          partitions: [{ topic: name, partition: 0, offset: 3, metadata: nil, error: nil }]
        )
      end

      let(:original_kafka) { Karafka::App.config.kafka.dup }

      before do
        original_kafka
        Karafka::App.config.kafka[:"isolation.level"] = "read_uncommitted"

        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:list_consumer_group_offsets).and_return(handle)
        allow(handle).to receive(:wait).and_return(report)
      end

      after { Karafka::App.config.kafka.replace(original_kafka) }

      it "does not ask for stable offsets" do
        expect(results).to eq(cg_id => { name => { 0 => 3 } })
        expect(admin)
          .to have_received(:list_consumer_group_offsets)
          .with(cg_id, require_stable_offsets: false)
      end
    end

    context "when fetching the committed offsets fails with a non-transient error" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { instance_double(Rdkafka::Admin) }
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }
      let(:handle) { instance_double(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }

      before do
        allow(described_class).to receive(:new).and_return(instance)
        allow(instance).to receive(:with_admin).and_yield(admin)
        allow(admin).to receive(:list_consumer_group_offsets).and_return(handle)
        allow(handle).to receive(:wait).and_raise(error)
      end

      it "raises the error without retrying" do
        expect { results }.to raise_error(error)
        expect(handle).to have_received(:wait).once
      end
    end
  end

  describe "#list" do
    subject(:listing) { described_class.list }

    let(:instance) { described_class.new }
    let(:allowed_states) do
      %i[unknown preparing_rebalance completing_rebalance stable dead empty]
    end

    before { allow(described_class).to receive(:new).and_return(instance) }

    context "when the broker responds normally" do
      before { allow(described_class).to receive(:new).and_call_original }

      it "returns an array of cooked entries" do
        expect(listing).to be_a(Array)

        listing.each do |entry|
          expect(entry[:group_id]).to be_a(String)
          expect(allowed_states).to include(entry[:state])
        end
      end
    end

    context "when normalizing the librdkafka numeric states" do
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupsReport,
          errors: [],
          groups: [
            {
              group_id: "g-stable",
              state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_STABLE
            },
            {
              group_id: "g-empty",
              state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_EMPTY
            },
            { group_id: "g-weird", state: 999 }
          ]
        )
      end

      before { allow(instance).to receive(:with_admin).and_return(report) }

      it "maps each numeric state to its cooked symbol and unknown codes to :unknown" do
        expect(listing).to eq(
          [
            { group_id: "g-stable", state: :stable },
            { group_id: "g-empty", state: :empty },
            { group_id: "g-weird", state: :unknown }
          ]
        )
      end
    end

    context "when librdkafka returns a UTF-8 non-ASCII consumer group id as BINARY" do
      let(:group_id) { "g-zażółć" }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupsReport,
          errors: [],
          groups: [
            {
              group_id: group_id.b,
              state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_EMPTY
            }
          ]
        )
      end

      before { allow(instance).to receive(:with_admin).and_return(report) }

      it { expect(listing.first[:group_id]).to eq(group_id) }
      it { expect(listing.first[:group_id].encoding).to eq(Encoding::UTF_8) }
    end

    context "when the listing is partial with per-broker errors" do
      let(:error) { Rdkafka::RdkafkaError.new(-1) }
      let(:report) do
        instance_double(
          Rdkafka::Admin::ListConsumerGroupsReport,
          groups: [],
          errors: [error]
        )
      end

      before { allow(instance).to receive(:with_admin).and_return(report) }

      it "surfaces the first per-broker error instead of returning a partial listing" do
        expect { listing }.to raise_error(error)
      end
    end
  end

  describe "#describe" do
    subject(:descriptions) { described_class.describe(*group_ids) }

    let(:group_ids) { [group_id] }
    let(:group_id) { SecureRandom.uuid }
    let(:instance) { described_class.new }
    let(:admin) { instance_double(Rdkafka::Admin) }
    let(:coordinator) { { id: 1, host: "127.0.0.1", port: 9092, rack: nil } }
    let(:not_ready_error) { Rdkafka::RdkafkaError.new(16) }

    def group_report(*groups)
      report = instance_double(Rdkafka::Admin::DescribeConsumerGroupsReport, groups: groups)
      instance_double(Rdkafka::Admin::DescribeConsumerGroupsHandle, wait: report)
    end

    def described_group(id, state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_DEAD)
      {
        group_id: id,
        error: nil,
        is_simple_consumer_group: false,
        state: state,
        state_name: "Dead",
        type: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_CLASSIC,
        type_name: "Classic",
        partition_assignor: "range",
        coordinator: coordinator,
        authorized_operations: nil,
        members: []
      }
    end

    before do
      allow(described_class).to receive(:new).and_return(instance)
      allow(instance).to receive(:with_admin).and_yield(admin)
    end

    context "when no consumer groups are requested" do
      let(:group_ids) { [] }

      it { expect(descriptions).to eq([]) }
    end

    context "when a single consumer group is requested" do
      before { allow(described_class).to receive(:new).and_call_original }

      it "returns an array with it" do
        expect(descriptions.map { |group| group[:group_id] }).to eq([group_id])
        expect(descriptions.map { |group| group[:state] }).to eq(%i[dead])
      end
    end

    context "when the consumer groups are requested as an array" do
      subject(:descriptions) { described_class.describe(group_ids) }

      let(:group_ids) { [SecureRandom.uuid, SecureRandom.uuid] }

      before { allow(described_class).to receive(:new).and_call_original }

      it { expect(descriptions.map { |group| group[:group_id] }).to eq(group_ids) }
    end

    context "when the consumer groups do not exist" do
      let(:group_ids) { [SecureRandom.uuid, SecureRandom.uuid] }

      before { allow(described_class).to receive(:new).and_call_original }

      it "reports each of them as dead with no members, in the requested order" do
        expect(descriptions.map { |group| group[:group_id] }).to eq(group_ids)
        expect(descriptions.map { |group| group[:state] }).to eq(%i[dead dead])
        expect(descriptions.map { |group| group[:members] }).to eq([[], []])
      end
    end

    context "when a consumer group id has UTF-8 non-ASCII characters" do
      let(:group_ids) { ["#{SecureRandom.uuid}-zażółć", SecureRandom.uuid] }

      before { allow(described_class).to receive(:new).and_call_original }

      it "describes it and keeps the requested order" do
        expect(descriptions.map { |group| group[:group_id] }).to eq(group_ids)
        expect(descriptions.map { |group| group[:state] }).to eq(%i[dead dead])
      end

      it { expect(descriptions.first[:group_id].encoding).to eq(Encoding::UTF_8) }
    end

    {
      "not valid UTF-8" => "zażółć".encode("ISO-8859-2"),
      "not valid UTF-8 and tagged as BINARY" => "\xFF".b,
      "not a String" => :billing,
      "with a null byte" => "billing\0x",
      "encoded as UTF-16LE" => "billing".encode("UTF-16LE")
    }.each do |case_name, invalid_id|
      context "when a consumer group id is #{case_name}" do
        let(:group_ids) { [group_id, invalid_id] }

        before { allow(admin).to receive(:describe_consumer_groups) }

        it "raises before describing any consumer group" do
          expect { descriptions }.to raise_error(Karafka::Errors::InvalidConfigurationError)
          expect(admin).not_to have_received(:describe_consumer_groups)
        end
      end
    end

    context "when the same UTF-8 non-ASCII id is requested in UTF-8 and in BINARY" do
      let(:non_ascii_id) { "#{SecureRandom.uuid}-zażółć" }
      let(:group_ids) { [non_ascii_id, non_ascii_id.b, group_id] }

      before { allow(described_class).to receive(:new).and_call_original }

      it "describes it once and returns it in UTF-8 for each request" do
        expect(descriptions.map { |group| group[:group_id] })
          .to eq([non_ascii_id, non_ascii_id, group_id])
        expect(descriptions.map { |group| group[:state] }).to eq(%i[dead dead dead])
      end
    end

    context "when building the consumer group description" do
      let(:group) do
        described_group(group_id, state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_STABLE)
          .merge(
            members: [
              {
                member_id: "m1",
                client_id: "c1",
                group_instance_id: nil,
                host: "/127.0.0.1",
                assignment: { "t1" => [0, 1] },
                target_assignment: nil
              }
            ]
          )
      end

      before { allow(admin).to receive(:describe_consumer_groups).and_return(group_report(group)) }

      it "returns the consumer group with a symbol state and its members" do
        expect(descriptions).to eq(
          [
            {
              group_id: group_id,
              state: :stable,
              type: :classic,
              partition_assignor: "range",
              coordinator: coordinator,
              members: [
                {
                  member_id: "m1",
                  client_id: "c1",
                  group_instance_id: nil,
                  host: "/127.0.0.1",
                  assignment: { "t1" => [0, 1] },
                  target_assignment: nil
                }
              ]
            }
          ]
        )
      end
    end

    context "when librdkafka returns the description strings as BINARY" do
      let(:group_id) { "g-zażółć" }
      let(:group) do
        described_group(group_id.b, state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_STABLE)
          .merge(
            partition_assignor: "range".b,
            coordinator: { id: 1, host: "127.0.0.1".b, port: 9092, rack: "rack-ąę".b },
            members: [
              {
                member_id: "m-ąę".b,
                client_id: "c-ąę".b,
                group_instance_id: "i-ąę".b,
                host: "/127.0.0.1".b,
                assignment: { "t1".b => [0, 1] },
                target_assignment: { "t2".b => [2] }
              }
            ]
          )
      end
      let(:description) { descriptions.first }
      let(:member) { description[:members].first }

      before { allow(admin).to receive(:describe_consumer_groups).and_return(group_report(group)) }

      it "returns them as UTF-8" do
        expect(description[:group_id]).to eq(group_id)
        expect(description[:coordinator]).to eq(
          { id: 1, host: "127.0.0.1", port: 9092, rack: "rack-ąę" }
        )
        expect(member).to eq(
          {
            member_id: "m-ąę",
            client_id: "c-ąę",
            group_instance_id: "i-ąę",
            host: "/127.0.0.1",
            assignment: { "t1" => [0, 1] },
            target_assignment: { "t2" => [2] }
          }
        )
      end

      it "returns no BINARY strings" do
        strings = [
          description[:group_id],
          description[:partition_assignor],
          *description[:coordinator].values_at(:host, :rack),
          *member.values_at(:member_id, :client_id, :group_instance_id, :host),
          *member[:assignment].keys,
          *member[:target_assignment].keys
        ]

        expect(strings.map(&:encoding).uniq).to eq([Encoding::UTF_8])
      end
    end

    context "when the consumer group has no coordinator" do
      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(group_report(described_group(group_id).merge(coordinator: nil)))
      end

      it { expect(descriptions.first[:coordinator]).to be_nil }
    end

    context "when mapping the librdkafka numeric types" do
      let(:group_ids) { %w[g-consumer g-unknown g-weird] }

      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(
            group_report(
              described_group("g-consumer")
                .merge(type: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_CONSUMER),
              described_group("g-unknown")
                .merge(type: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_UNKNOWN),
              described_group("g-weird").merge(type: 99)
            )
          )
      end

      it "maps each numeric type to its symbol and unknown codes to :unknown" do
        expect(descriptions.map { |group| group[:type] }).to eq(%i[consumer unknown unknown])
      end
    end

    context "when the broker returns the consumer groups in a different order" do
      let(:group_ids) { %w[g1 g2] }

      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(group_report(described_group("g2"), described_group("g1")))
      end

      it "returns them in the requested order" do
        expect(descriptions.map { |group| group[:group_id] }).to eq(%w[g1 g2])
      end
    end

    context "when a consumer group could not be described" do
      let(:error) { Rdkafka::RdkafkaError.new(-1) }

      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(group_report({ group_id: group_id, error: error }))
      end

      it "raises the consumer group error without retrying" do
        expect { descriptions }.to raise_error(error)
        expect(admin).to have_received(:describe_consumer_groups).once
      end
    end

    context "when a coordinator is not ready yet and then becomes ready" do
      let(:group_ids) { %w[g1 g2] }

      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(
            group_report(described_group("g1"), { group_id: "g2", error: not_ready_error }),
            group_report({ group_id: "g2", error: not_ready_error }),
            group_report(described_group("g2"))
          )
      end

      it "retries only the not ready consumer groups within one admin client" do
        expect(descriptions.map { |group| group[:group_id] }).to eq(%w[g1 g2])
        expect(admin).to have_received(:describe_consumer_groups).with(%w[g1 g2]).once
        expect(admin).to have_received(:describe_consumer_groups).with(%w[g2]).twice
        expect(instance).to have_received(:with_admin).once
      end
    end

    context "when a coordinator does not become ready in time" do
      before do
        allow(admin)
          .to receive(:describe_consumer_groups)
          .and_return(group_report({ group_id: group_id, error: not_ready_error }))
        allow(described_class).to receive(:max_retries_duration).and_return(0)
      end

      it "raises the coordinator error" do
        expect { descriptions }.to raise_error(not_ready_error)
      end
    end
  end

  describe "#trigger_rebalance" do
    subject(:trigger) { described_class.trigger_rebalance(group_id) }

    let(:group_id) { SecureRandom.uuid }

    context "when consumer group is not in routing" do
      it "expect to raise InvalidConfigurationError with proper message" do
        expect { trigger }.to raise_error(
          Karafka::Errors::InvalidConfigurationError,
          /not found in routing/
        )
      end
    end

    # Successful case is tested in integration specs since it requires proper routing setup
  end

  describe "#isolation_level" do
    it { expect(described_class.new.isolation_level).to eq(Karafka::Admin::IsolationLevels::READ_COMMITTED) }

    it "expect to follow the custom kafka isolation level" do
      admin = described_class.new(kafka: { "isolation.level": "read_uncommitted" })

      expect(admin.isolation_level).to eq(Karafka::Admin::IsolationLevels::READ_UNCOMMITTED)
    end
  end

  describe ".isolation_level" do
    it { expect(described_class.isolation_level).to eq(Karafka::Admin::IsolationLevels::READ_COMMITTED) }
  end
end
