# frozen_string_literal: true

describe_current do
  let(:admin_consumer_groups) { described_class }

  let(:topic_name) { generate_topic_name }
  let(:name2) { generate_topic_name }

  # Builds the instance before `new` is stubbed, as building it calls `new`
  def stub_new(instance)
    described_class.stubs(:new).returns(instance)
  end

  # Mocha `yields` returns nil, while the code uses the value its `with_admin` block returns
  def yield_admin(target, admin, calls = [])
    target.define_singleton_method(:with_admin) do |&block|
      calls << block
      block.call(admin)
    end
  end

  describe "#seek" do
    let(:seeking) { described_class.seek(cg_id, map) }

    let(:cg_id) { SecureRandom.uuid }
    let(:topic) { topic_name }
    let(:partition) { 0 }
    let(:offset) { 0 }
    let(:map) { { topic => { partition => offset } } }

    before { Karafka::Admin::Topics.create(topic, 1, 1) }

    context "when given consumer group does not exist" do
      it "expect not to throw error and operate" do
        assert_same true, seeking
      end
    end

    context "when the consumer group id has a null byte" do
      let(:cg_id) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:with_admin_calls) { [] }

      before do
        stub_new(instance)
        instance.stubs(:with_admin).with { |*args| with_admin_calls << args }
      end

      it "raises without committing any offsets" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { seeking }
        assert_empty with_admin_calls
      end
    end

    context "when a topic name has a null byte" do
      let(:offset) { 5 }
      let(:map) { { "#{topic}\0x" => { partition => offset } } }

      it "raises and keeps the committed offsets" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { seeking }
        assert_equal({ cg_id => {} }, described_class.read_committed_offsets(cg_id))
      end
    end

    context "when seeking to an unknown target" do
      let(:offset) { "earliestt" }

      it { assert_raises(TypeError) { seeking } }
    end

    context "when seeking to a Float offset" do
      let(:offset) { 5.0 }

      before { PRODUCERS.regular.produce_many_sync(Array.new(10) { { topic: topic, payload: "1" } }) }

      it "expect to change the offset to it" do
        seeking

        assert_equal(
          { cg_id => { topic => { 0 => { offset: 5, lag: 5 } } } },
          described_class.read_lags_with_offsets({ cg_id => [topic] })
        )
      end
    end

    context "when using the topic level map" do
      let(:map) { { topic => offset } }

      it "expect not to throw error and operate" do
        seeking
      end
    end

    context "when using the topic level map with time reference on empty topic" do
      let(:offset) { Time.now - 60 }
      let(:map) { { topic => offset } }

      it "expect not to throw error and operate" do
        seeking
      end
    end

    context "when there is nothing to seek" do
      let(:map) { {} }

      it { assert_same true, seeking }
    end

    context "when seeking to a negative offset" do
      let(:offset) { -1 }

      it "expect to skip it" do
        seeking

        assert_equal(
          { cg_id => { topic => { 0 => { offset: -1, lag: -1 } } } },
          described_class.read_lags_with_offsets({ cg_id => [topic] })
        )
      end
    end

    context "when seeking to a special offset value" do
      let(:offset) { "earliest" }

      it "does not change the caller partitions hash" do
        seeking

        assert_equal({ topic => { partition => "earliest" } }, map)
      end
    end

    context "when the input hash is deeply frozen" do
      let(:map) { { topic => { partition => 5 }.freeze }.freeze }

      it "does not raise and moves the committed offset" do
        seeking

        committed = described_class.read_committed_offsets(cg_id)[cg_id][topic]

        assert_equal({ partition => 5 }, committed)
      end
    end

    context "when altering the offsets" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::AlterConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(25) }

      before do
        stub_new(instance)
        yield_admin(instance, admin)
        admin.stubs(:alter_consumer_group_offsets).returns(handle)
      end

      context "when seeking to a time" do
        let(:offset) { Time.now - 60 }
        let(:list_handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsHandle) }
        let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsReport) }
        let(:list_offsets_calls) { [] }

        before do
          admin.stubs(:list_offsets).with { |*args| list_offsets_calls << args }.returns(list_handle)
          list_handle.stubs(:wait).returns(report)
          report.stubs(:offsets).returns([{ topic: topic, partition: 0, offset: 2 }])
          handle.stubs(:wait)
        end

        it "expect to resolve it with the configured isolation level" do
          seeking

          assert_includes(
            list_offsets_calls.map { |args| args.drop(1) },
            [{ isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED }]
          )
        end
      end

      context "when the consumer group has active members" do
        before { handle.stubs(:wait).raises(error) }

        it "expect to raise a consumer group not empty error" do
          raised = assert_raises(Karafka::Errors::ConsumerGroupNotEmptyError) { seeking }

          assert_match(/#{cg_id}/, raised.message)
        end
      end

      context "when Kafka rejects the change with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        before { handle.stubs(:wait).raises(error) }

        it { assert_same error, assert_raises(Rdkafka::RdkafkaError) { seeking } }
      end

      context "when the coordinator is not ready yet and then becomes ready" do
        let(:error) { Rdkafka::RdkafkaError.new(16) }
        let(:wait_calls) { [] }

        before do
          described_class.stubs(:retry_backoff).returns(1)

          handle.stubs(:wait).with { |*args| wait_calls << args }.raises(error).then.returns(nil)
        end

        it "expect to retry the alter" do
          seeking

          assert_equal 2, wait_calls.size
        end
      end
    end

    context "when building the commit partition lists" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::AlterConsumerGroupOffsetsHandle) }
      let(:map) { { topic => { 0 => 0, 1 => 1, 2 => 2 } } }
      let(:reverse_bangs) { [0] }
      let(:tpl_class) { Rdkafka::Consumer::TopicPartitionList }

      before do
        stub_new(instance)
        yield_admin(instance, admin)
        admin.stubs(:alter_consumer_group_offsets).returns(handle)
        handle.stubs(:wait)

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

        original_new = tpl_class.method(:new)

        tpl_class.define_singleton_method(:new) do |*|
          original_new.call(tracking_hash.new)
        end
      end

      after { tpl_class.singleton_class.remove_method(:new) }

      it "deduplicates each topic partition list once and not once per each added partition" do
        seeking

        assert_equal 2, reverse_bangs[0]
      end

      context "when the references are time based" do
        let(:map) { { topic => { 0 => reference_time, 1 => reference_time, 2 => reference_time } } }
        let(:reference_time) { Time.now - 60 }
        let(:list_handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsHandle) }
        let(:report) { stub.responds_like_instance_of(Rdkafka::Admin::ListOffsetsReport) }

        before do
          admin.stubs(:list_offsets).returns(list_handle)
          list_handle.stubs(:wait).returns(report)
          report.stubs(:offsets).returns(
            [
              { topic: topic, partition: 0, offset: 1 },
              { topic: topic, partition: 1, offset: 2 },
              { topic: topic, partition: 2, offset: 3 }
            ]
          )
        end

        it "deduplicates each topic partition list once and not once per each resolved partition" do
          seeking

          assert_equal 4, reverse_bangs[0]
        end

        context "when the resolved offsets contain a duplicated partition" do
          let(:map) { { topic => { 0 => reference_time, 1 => reference_time } } }
          let(:altered) { [] }

          before do
            report.stubs(:offsets).returns(
              [
                { topic: topic, partition: 0, offset: 1 },
                { topic: topic, partition: 1, offset: 2 },
                { topic: topic, partition: 0, offset: 9 }
              ]
            )
            admin
              .stubs(:alter_consumer_group_offsets)
              .with { |_group_id, tpl| altered << tpl }
              .returns(handle)
          end

          it "keeps the newest offset of the duplicated partition at the end of the list" do
            seeking

            assert_equal 1, altered.size
            committed = altered.first.to_h[topic].map do |partition|
              [partition.partition, partition.offset]
            end

            assert_equal([[1, 2], [0, 9]], committed)
          end
        end
      end
    end
  end

  describe "#copy" do
    let(:copy) { described_class.copy(previous_name, new_name, topics) }

    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    context "when old name does not exist" do
      it "expect not to raise error because it will not have offsets for old cg" do
        assert_same false, copy
      end
    end

    context "when old name exists but no topics to migrate are given" do
      let(:topics) { [] }

      it { copy }
      it { assert_same false, copy }
    end

    context "when requested topics do not exist but CG does" do
      before do
        Karafka::Admin::Topics.create(topic_name, 1, 1)
        described_class.seek(previous_name, topic_name => { 0 => 10 })
      end

      it { copy }
      it { assert_same false, copy }
    end

    %i[previous_name new_name].each do |id_name|
      context "when the #{id_name} has a null byte" do
        let(id_name) { "#{rand}\0x" }
        let(:instance) { described_class.new }
        let(:read_calls) { [] }

        before do
          stub_new(instance)
          instance.stubs(:read_lags_with_offsets).with { |*args| read_calls << args }
        end

        it "raises before reading any offsets" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { copy }
          assert_empty read_calls
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:topics) { ["#{rand}\0x"] }

      it "raises" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { copy }
      end
    end
  end

  describe "#rename" do
    let(:rename) { described_class.rename(previous_name, new_name, topics) }

    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    context "when old name does not exist" do
      it { assert_same false, rename }
    end

    context "when old name exists but no topics to migrate are given" do
      let(:topics) { [] }

      it { rename }
    end

    context "when requested topics do not exist but CG does" do
      before do
        Karafka::Admin::Topics.create(topic_name, 1, 1)
        described_class.seek(previous_name, topic_name => { 0 => 10 })
      end

      it { rename }
      it { assert_same false, rename }
    end

    context "when a consumer group id has a null byte" do
      let(:group_id) { SecureRandom.uuid }
      let(:topics) { [topic_name] }
      let(:offsets) { described_class.read_committed_offsets(group_id) }

      before do
        Karafka::Admin::Topics.create(topic_name, 1, 1)
        described_class.seek(group_id, topic_name => { 0 => 10 })
      end

      context "when it is the new name" do
        let(:previous_name) { group_id }
        let(:new_name) { "#{SecureRandom.uuid}\0x" }

        it "raises and keeps the previous consumer group with its offsets" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { rename }
          assert_equal({ group_id => { topic_name => { 0 => 10 } } }, offsets)
        end
      end

      context "when it is the previous name" do
        let(:previous_name) { "#{group_id}\0x" }

        it "raises and keeps the consumer group named by its part before the null byte" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { rename }
          assert_equal({ group_id => { topic_name => { 0 => 10 } } }, offsets)
        end
      end
    end

    context "when a topic name has a null byte" do
      let(:topics) { ["#{rand}\0x"] }

      it "raises" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { rename }
      end
    end

    context "when the previous consumer group has active members" do
      let(:instance) { described_class.new }
      let(:copy_calls) { [] }

      before do
        stub_new(instance)
        instance.stubs(:describe).with(previous_name).returns([{ members: [{}] }])
        instance.stubs(:copy).with { |*args| copy_calls << args }
      end

      it "expect to raise a consumer group not empty error without copying" do
        raised = assert_raises(Karafka::Errors::ConsumerGroupNotEmptyError) { rename }

        assert_equal previous_name, raised.message
        assert_empty copy_calls
      end

      context "when the previous consumer group should not be deleted" do
        let(:rename) do
          described_class.rename(previous_name, new_name, topics, delete_previous: false)
        end

        it "expect to raise a consumer group not empty error without copying" do
          raised = assert_raises(Karafka::Errors::ConsumerGroupNotEmptyError) { rename }

          assert_equal previous_name, raised.message
          assert_empty copy_calls
        end
      end
    end
  end

  describe "#delete" do
    let(:deletion) { described_class.delete(cg_id) }

    context "when requested consumer group does not exist" do
      let(:cg_id) { SecureRandom.uuid }

      it do
        assert_raises(Rdkafka::RdkafkaError) { deletion }
      end
    end

    context "when the consumer group id has a null byte" do
      let(:cg_id) { "#{SecureRandom.uuid}\0x" }
      let(:instance) { described_class.new }
      let(:with_admin_calls) { [] }

      before do
        stub_new(instance)
        instance.stubs(:with_admin).with { |*args| with_admin_calls << args }
      end

      it "raises without deleting any consumer group" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { deletion }
        assert_empty with_admin_calls
      end
    end

    context "when Kafka rejects the deletion" do
      let(:cg_id) { SecureRandom.uuid }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::DeleteGroupsHandle) }

      before do
        stub_new(instance)
        yield_admin(instance, admin)
        admin.stubs(:delete_group).returns(handle)
        handle.stubs(:wait).raises(error)
      end

      context "when the consumer group has active members" do
        let(:error) { Rdkafka::RdkafkaError.new(68) }

        it "expect to raise a consumer group not empty error" do
          raised = assert_raises(Karafka::Errors::ConsumerGroupNotEmptyError) { deletion }

          assert_equal cg_id, raised.message
        end
      end

      context "when it fails with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        it { assert_same error, assert_raises(Rdkafka::RdkafkaError) { deletion } }
      end
    end

    # The case where given consumer group exists we check in the integrations, because it is
    # much easier to test with integrations on created consumer group
  end

  describe "#delete_offsets" do
    let(:deletion) { described_class.delete_offsets(cg_id, topics) }

    let(:cg_id) { SecureRandom.uuid }
    let(:offsets) do
      described_class.read_lags_with_offsets({ cg_id => [topic_name, name2] })[cg_id]
    end

    before do
      Karafka::Admin::Topics.create(topic_name, 2, 1)
      Karafka::Admin::Topics.create(name2, 1, 1)
      described_class.seek(cg_id, { topic_name => { 0 => 1, 1 => 2 }, name2 => { 0 => 3 } })
    end

    context "when deleting offsets of all the partitions of a topic" do
      let(:topics) { [topic_name] }

      it "expect to delete them and keep offsets of other topics" do
        assert_same true, deletion
        assert_equal(
          { 0 => -1, 1 => -1 },
          offsets[topic_name].transform_values { |details| details[:offset] }
        )
        assert_equal 3, offsets[name2][0][:offset]
      end
    end

    context "when deleting offsets of selected partitions of a topic" do
      let(:topics) { { topic_name => [1] } }

      it "expect to delete only them" do
        assert_same true, deletion
        assert_equal(
          { 0 => 1, 1 => -1 },
          offsets[topic_name].transform_values { |details| details[:offset] }
        )
        assert_equal 3, offsets[name2][0][:offset]
      end
    end

    context "when no topics are given" do
      let(:topics) { [] }
      let(:instance) { described_class.new }
      let(:with_admin_calls) { [] }

      before do
        stub_new(instance)
        instance.stubs(:with_admin).with { |*args| with_admin_calls << args }
      end

      it "expect not to call Kafka" do
        assert_same true, deletion
        assert_empty with_admin_calls
      end
    end

    context "when the consumer group id has a null byte" do
      let(:deletion) { described_class.delete_offsets("#{cg_id}\0x", { topic_name => [0] }) }

      it "raises and keeps the offsets of the consumer group named by its part before it" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { deletion }
        assert_equal(
          { 0 => 1, 1 => 2 },
          offsets[topic_name].transform_values { |details| details[:offset] }
        )
      end
    end

    context "when a topic name has a null byte" do
      let(:deletion) { described_class.delete_offsets(cg_id, ["#{topic_name}\0x"]) }

      it "raises and keeps the offsets of the requested topics" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { deletion }
        assert_equal(
          { 0 => 1, 1 => 2 },
          offsets[topic_name].transform_values { |details| details[:offset] }
        )
      end
    end

    context "when a topic name has a null byte in the hash form" do
      let(:deletion) { described_class.delete_offsets(cg_id, { "#{topic_name}\0x" => [0] }) }

      it "raises and keeps the offsets of the requested topics" do
        assert_raises(Karafka::Errors::InvalidArgumentError) { deletion }
        assert_equal(
          { 0 => 1, 1 => 2 },
          offsets[topic_name].transform_values { |details| details[:offset] }
        )
      end
    end

    context "when requested consumer group does not exist" do
      let(:deletion) { described_class.delete_offsets(SecureRandom.uuid, [topic_name]) }

      it { assert_raises(Rdkafka::RdkafkaError) { deletion } }
    end

    context "when Kafka rejects the deletion" do
      let(:topics) { { topic_name => [0, 1] } }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) do
        stub.responds_like_instance_of(Rdkafka::Admin::DeleteConsumerGroupOffsetsHandle)
      end
      let(:report) do
        stub.responds_like_instance_of(Rdkafka::Admin::DeleteConsumerGroupOffsetsReport)
      end
      let(:partitions) { [] }
      let(:delete_calls) { [] }

      before do
        stub_new(instance)
        yield_admin(instance, admin)
        admin
          .stubs(:delete_consumer_group_offsets)
          .with { |*args| delete_calls << args }
          .returns(handle)
        report.stubs(:partitions).returns(partitions)
        handle.stubs(:wait).with(has_entry(raise_response_error: false)).returns(report)
      end

      context "when the consumer group is subscribed to some of the topics" do
        let(:subscribed) { Rdkafka::RdkafkaError.new(86) }
        let(:partitions) do
          [
            { topic: topic_name, partition: 0, offset: -1, error: subscribed },
            { topic: topic_name, partition: 1, offset: -1, error: subscribed },
            { topic: name2, partition: 0, offset: -1, error: nil }
          ]
        end

        it "expect to raise an error naming every rejected partition only" do
          raised = assert_raises(Karafka::Errors::ConsumerGroupSubscribedToTopicError) { deletion }

          assert_equal "#{cg_id}: #{topic_name}#0, #{topic_name}#1", raised.message
        end
      end

      context "when a partition is rejected with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(3) }
        let(:partitions) { [{ topic: topic_name, partition: 9, offset: -1, error: error }] }

        before do
          handle.stubs(:wait).with { |options| options.keys == %i[max_wait_timeout_ms] }.raises(error)
        end

        it "expect to raise the rdkafka error, not the subscribed one" do
          raised = assert_raises(Rdkafka::RdkafkaError) { deletion }

          assert_same error, raised
          assert_equal :unknown_topic_or_part, raised.code
        end
      end

      context "when Kafka rejects it with another error" do
        let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }

        before do
          handle.stubs(:wait).with { |options| options.keys == %i[max_wait_timeout_ms] }.raises(error)
        end

        it { assert_same error, assert_raises(Rdkafka::RdkafkaError) { deletion } }
      end

      context "when the coordinator is not ready yet and then becomes ready" do
        let(:error) { Rdkafka::RdkafkaError.new(16) }

        before do
          described_class.stubs(:retry_backoff).returns(1)

          handle
            .stubs(:wait)
            .with { |options| options.keys == %i[max_wait_timeout_ms] }
            .raises(error)
            .then
            .returns(nil)
        end

        it "expect to retry the deletion" do
          assert_same true, deletion
          assert_equal 2, delete_calls.size
        end
      end
    end
  end

  describe "#read_lags_with_offsets" do
    let(:results) { described_class.read_lags_with_offsets(cgs_t) }

    context "when we query for a non-existent topic with a non-existing CG" do
      let(:cgs_t) { { "doesnotexist" => ["doesnotexisttopic"] } }

      it { assert_equal({ "doesnotexist" => { "doesnotexisttopic" => {} } }, results) }
    end

    context "when a consumer group id has a null byte" do
      let(:cgs_t) { { "doesnotexist" => [topic_name], "doesnotexist\0x" => [topic_name] } }

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { results } }
    end

    context "when a topic name has a null byte" do
      let(:cgs_t) { { "doesnotexist" => ["doesnotexisttopic\0x"] } }

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { results } }
    end

    context "when querying existing topic with a CG that never consumed it" do
      before do
        Karafka::Admin::Topics.create(topic_name, 1, 1)
        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1")
      end

      let(:cgs_t) { { "doesnotexist" => [topic_name] } }

      it do
        assert_equal(
          { "doesnotexist" => { topic_name => { 0 => { lag: -1, offset: -1 } } } },
          results
        )
      end
    end

    context "when querying existing topic with a CG that consumed it" do
      before do
        Karafka::Admin::Topics.create(topic_name, 2, 1)
        3.times { PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1", partition: 0) }
        described_class.seek(cg_id, topic_name => { 0 => 1 })
      end

      let(:cg_id) { SecureRandom.uuid }
      let(:cgs_t) { { cg_id => [topic_name] } }

      it "expect to return committed offsets and lags" do
        assert_equal(
          {
            cg_id => {
              topic_name => { 0 => { offset: 1, lag: 2 }, 1 => { offset: -1, lag: -1 } }
            }
          },
          results
        )
      end
    end

    context "when the committed offsets are not stable yet and then become stable" do
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:cgs_t) { { "group" => [topic_name] } }
      let(:error) { Rdkafka::RdkafkaError.new(88) }
      let(:report) do
        stub(
          partitions: [{ topic: topic_name, partition: 0, offset: nil, metadata: nil, error: nil }]
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsReport)
      end
      let(:metadata_double) do
        stub(topics: [{ topic_name: topic_name, partition_count: 1 }])
          .responds_like_instance_of(Rdkafka::Metadata)
      end
      let(:wait_calls) { [] }
      let(:list_calls) { [] }

      before do
        stub_new(instance)
        described_class.stubs(:retry_backoff).returns(1)
        yield_admin(instance, admin)
        admin.stubs(:metadata).returns(metadata_double)
        admin
          .stubs(:list_consumer_group_offsets)
          .with { |*args| list_calls << args }
          .returns(handle)

        handle
          .stubs(:wait)
          .with { |*args| wait_calls << args }
          .raises(error)
          .then
          .returns(report)
      end

      it "expect to retry and ask for stable offsets" do
        assert_equal({ "group" => { topic_name => { 0 => { offset: -1, lag: -1 } } } }, results)
        assert_equal 2, wait_calls.size

        matching = list_calls.select do |group, options|
          group == "group" &&
            options.keys == %i[topic_partition_list require_stable_offsets] &&
            options[:require_stable_offsets] == true
        end

        assert_equal 2, matching.size
      end
    end

    context "when running on an external client" do
      let(:results) do
        described_class
          .new(external_client: external_client)
          .read_lags_with_offsets(cgs_t)
      end

      let(:committed_calls) { [] }

      before do
        Karafka::Admin::Topics.create(topic_name, 1, 1)
        PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1")

        original_committed = external_client.method(:committed)
        calls = committed_calls

        external_client.define_singleton_method(:committed) do |*args, **kwargs|
          calls << args
          original_committed.call(*args, **kwargs)
        end
      end

      after { external_client.close }

      let(:external_client) do
        Rdkafka::Config.new(
          Karafka::App.config.kafka.merge("group.id": "doesnotexist")
        ).consumer
      end

      let(:cgs_t) { { "doesnotexist" => [topic_name] } }

      it "expect to read via the admin API and leave the external client untouched and open" do
        assert_equal(
          { "doesnotexist" => { topic_name => { 0 => { lag: -1, offset: -1 } } } },
          results
        )
        assert_empty committed_calls
        assert_same false, external_client.closed?
      end
    end
  end

  describe "#read_committed_offsets" do
    let(:results) { described_class.read_committed_offsets(*group_ids) }

    let(:cg_id) { SecureRandom.uuid }
    let(:cg_id2) { SecureRandom.uuid }

    context "when no consumer groups are requested" do
      let(:group_ids) { [] }

      it { assert_equal({}, results) }
    end

    context "when a consumer group has no committed offsets" do
      let(:group_ids) { [cg_id] }

      it { assert_equal({ cg_id => {} }, results) }
    end

    context "when a consumer group id has a null byte" do
      let(:group_ids) { [cg_id, "#{cg_id}\0x"] }

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { results } }
    end

    context "when several consumer groups committed offsets" do
      before do
        Karafka::Admin::Topics.create(topic_name, 3, 1)
        Karafka::Admin::Topics.create(name2, 1, 1)
        3.times { PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1", partition: 0) }
        2.times { PRODUCERS.regular.produce_sync(topic: topic_name, payload: "1", partition: 2) }
        PRODUCERS.regular.produce_sync(topic: name2, payload: "1")
        described_class.seek(cg_id, topic_name => { 0 => 3, 2 => 1 }, name2 => { 0 => 1 })
        described_class.seek(cg_id2, topic_name => { 2 => 2 })
      end

      let(:group_ids) { [cg_id2, "never-consumed-#{cg_id}", cg_id] }

      it "returns only committed partitions of each of them in the requested order" do
        assert_equal(
          {
            cg_id2 => { topic_name => { 2 => 2 } },
            "never-consumed-#{cg_id}" => {},
            cg_id => { topic_name => { 0 => 3, 2 => 1 }, name2 => { 0 => 1 } }
          },
          results
        )
        assert_equal group_ids, results.keys
      end
    end

    context "when the consumer groups are requested as an array" do
      let(:results) { described_class.read_committed_offsets(group_ids) }

      let(:group_ids) { [cg_id, cg_id2] }

      it { assert_equal({ cg_id => {}, cg_id2 => {} }, results) }
    end

    context "when a coordinator is not ready yet and then becomes ready" do
      let(:group_ids) { [cg_id, cg_id2] }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(14) }
      let(:report) do
        stub(
          partitions: [
            { topic: topic_name, partition: 0, offset: 5, metadata: nil, error: nil },
            { topic: topic_name, partition: 1, offset: nil, metadata: nil, error: nil }
          ]
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsReport)
      end
      let(:with_admin_calls) { [] }
      let(:wait_calls) { [] }
      let(:list_calls) { [] }

      before do
        stub_new(instance)
        described_class.stubs(:retry_backoff).returns(1)
        yield_admin(instance, admin, with_admin_calls)
        admin
          .stubs(:list_consumer_group_offsets)
          .with { |*args| list_calls << args }
          .returns(handle)

        handle
          .stubs(:wait)
          .with { |*args| wait_calls << args }
          .raises(error)
          .then
          .returns(report)
      end

      it "retries and asks for stable offsets without a partition list" do
        assert_equal(
          { cg_id => { topic_name => { 0 => 5 } }, cg_id2 => { topic_name => { 0 => 5 } } },
          results
        )
        assert_equal 3, wait_calls.size
        assert_equal 2, list_calls.count([cg_id, { require_stable_offsets: true }])
        assert_equal 1, list_calls.count([cg_id2, { require_stable_offsets: true }])
        assert_equal 1, with_admin_calls.size
      end
    end

    context "when the committed offsets are not stable yet and then become stable" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:error) { Rdkafka::RdkafkaError.new(88) }
      let(:report) do
        stub(
          partitions: [{ topic: topic_name, partition: 0, offset: 7, metadata: nil, error: nil }]
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsReport)
      end
      let(:wait_calls) { [] }
      let(:list_calls) { [] }

      before do
        stub_new(instance)
        described_class.stubs(:retry_backoff).returns(1)
        yield_admin(instance, admin)
        admin
          .stubs(:list_consumer_group_offsets)
          .with { |*args| list_calls << args }
          .returns(handle)

        handle
          .stubs(:wait)
          .with { |*args| wait_calls << args }
          .raises(error)
          .then
          .returns(report)
      end

      it "retries and asks for stable offsets" do
        assert_equal({ cg_id => { topic_name => { 0 => 7 } } }, results)
        assert_equal 2, wait_calls.size
        assert_equal 2, list_calls.count([cg_id, { require_stable_offsets: true }])
      end
    end

    context "when the isolation level is read_uncommitted" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:report) do
        stub(
          partitions: [{ topic: topic_name, partition: 0, offset: 3, metadata: nil, error: nil }]
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsReport)
      end
      let(:list_calls) { [] }

      let(:original_kafka) { Karafka::App.config.kafka.dup }

      before do
        original_kafka
        Karafka::App.config.kafka[:"isolation.level"] = "read_uncommitted"
        # `app_kafka` memoizes the kafka hash it read first, and other tests assign a new one
        described_class.stubs(:app_kafka).returns(Karafka::App.config.kafka)

        stub_new(instance)
        yield_admin(instance, admin)
        admin
          .stubs(:list_consumer_group_offsets)
          .with { |*args| list_calls << args }
          .returns(handle)
        handle.stubs(:wait).returns(report)
      end

      after { Karafka::App.config.kafka.replace(original_kafka) }

      it "does not ask for stable offsets" do
        assert_equal({ cg_id => { topic_name => { 0 => 3 } } }, results)
        assert_includes list_calls, [cg_id, { require_stable_offsets: false }]
      end

      it "keeps the isolation level for the lifetime of the instance" do
        instance.read_committed_offsets(cg_id)

        # A fresh read of the config would now ask for stable offsets; the cached level must not
        # follow it.
        described_class.stubs(:app_kafka).returns({ "isolation.level": "read_committed" })
        instance.read_committed_offsets(cg_id)

        assert_equal 2, list_calls.size
        assert_equal 2, list_calls.count([cg_id, { require_stable_offsets: false }])
      end
    end

    context "when fetching the committed offsets fails with a non-transient error" do
      let(:group_ids) { [cg_id] }
      let(:instance) { described_class.new }
      let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__STATE) }
      let(:handle) { stub.responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupOffsetsHandle) }
      let(:wait_calls) { [] }

      before do
        stub_new(instance)
        yield_admin(instance, admin)
        admin.stubs(:list_consumer_group_offsets).returns(handle)
        handle.stubs(:wait).with { |*args| wait_calls << args }.raises(error)
      end

      it "raises the error without retrying" do
        assert_same error, assert_raises(Rdkafka::RdkafkaError) { results }
        assert_equal 1, wait_calls.size
      end
    end
  end

  describe "#list" do
    let(:listing) { described_class.list }

    let(:instance) { described_class.new }
    let(:allowed_states) do
      %i[unknown preparing_rebalance completing_rebalance stable dead empty]
    end
    let(:instance_stubbed) { true }

    before { stub_new(instance) if instance_stubbed }

    context "when the broker responds normally" do
      let(:instance_stubbed) { false }

      it "returns an array of cooked entries" do
        assert_kind_of Array, listing

        listing.each do |entry|
          assert_kind_of String, entry[:group_id]
          assert_includes allowed_states, entry[:state]
        end
      end
    end

    context "when normalizing the librdkafka numeric states" do
      let(:report) do
        stub(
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
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupsReport)
      end

      before { instance.stubs(:with_admin).returns(report) }

      it "maps each numeric state to its cooked symbol and unknown codes to :unknown" do
        assert_equal(
          [
            { group_id: "g-stable", state: :stable },
            { group_id: "g-empty", state: :empty },
            { group_id: "g-weird", state: :unknown }
          ],
          listing
        )
      end
    end

    context "when librdkafka returns a UTF-8 non-ASCII consumer group id as BINARY" do
      let(:group_id) { "g-zażółć" }
      let(:report) do
        stub(
          errors: [],
          groups: [
            {
              group_id: group_id.b,
              state: Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_EMPTY
            }
          ]
        ).responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupsReport)
      end

      before { instance.stubs(:with_admin).returns(report) }

      it { assert_equal group_id, listing.first[:group_id] }
      it { assert_equal Encoding::UTF_8, listing.first[:group_id].encoding }
    end

    context "when the listing is partial with per-broker errors" do
      let(:error) { Rdkafka::RdkafkaError.new(-1) }
      let(:report) do
        stub(groups: [], errors: [error])
          .responds_like_instance_of(Rdkafka::Admin::ListConsumerGroupsReport)
      end

      before { instance.stubs(:with_admin).returns(report) }

      it "surfaces the first per-broker error instead of returning a partial listing" do
        assert_same error, assert_raises(Rdkafka::RdkafkaError) { listing }
      end
    end
  end

  describe "#describe" do
    let(:descriptions) { described_class.describe(*group_ids) }

    let(:group_ids) { [group_id] }
    let(:group_id) { SecureRandom.uuid }
    let(:instance) { described_class.new }
    let(:admin) { stub.responds_like_instance_of(Rdkafka::Admin) }
    let(:coordinator) { { id: 1, host: "127.0.0.1", port: 9092, rack: nil } }
    let(:not_ready_error) { Rdkafka::RdkafkaError.new(16) }
    let(:instance_stubbed) { true }
    let(:with_admin_calls) { [] }

    def group_report(*groups)
      report = stub(groups: groups)
        .responds_like_instance_of(Rdkafka::Admin::DescribeConsumerGroupsReport)
      stub(wait: report).responds_like_instance_of(Rdkafka::Admin::DescribeConsumerGroupsHandle)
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
      if instance_stubbed
        stub_new(instance)
        yield_admin(instance, admin, with_admin_calls)
      end
    end

    context "when no consumer groups are requested" do
      let(:group_ids) { [] }

      it { assert_equal [], descriptions }
    end

    context "when a single consumer group is requested" do
      let(:instance_stubbed) { false }

      it "returns an array with it" do
        assert_equal([group_id], descriptions.map { |group| group[:group_id] })
        assert_equal(%i[dead], descriptions.map { |group| group[:state] })
      end
    end

    context "when the consumer groups are requested as an array" do
      let(:descriptions) { described_class.describe(group_ids) }

      let(:group_ids) { [SecureRandom.uuid, SecureRandom.uuid] }
      let(:instance_stubbed) { false }

      it { assert_equal(group_ids, descriptions.map { |group| group[:group_id] }) }
    end

    context "when the consumer groups do not exist" do
      let(:group_ids) { [SecureRandom.uuid, SecureRandom.uuid] }
      let(:instance_stubbed) { false }

      it "reports each of them as dead with no members, in the requested order" do
        assert_equal(group_ids, descriptions.map { |group| group[:group_id] })
        assert_equal(%i[dead dead], descriptions.map { |group| group[:state] })
        assert_equal([[], []], descriptions.map { |group| group[:members] })
      end
    end

    context "when a consumer group id has UTF-8 non-ASCII characters" do
      let(:group_ids) { ["#{SecureRandom.uuid}-zażółć", SecureRandom.uuid] }
      let(:instance_stubbed) { false }

      it "describes it and keeps the requested order" do
        assert_equal(group_ids, descriptions.map { |group| group[:group_id] })
        assert_equal(%i[dead dead], descriptions.map { |group| group[:state] })
      end

      it { assert_equal Encoding::UTF_8, descriptions.first[:group_id].encoding }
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
        let(:describe_calls) { [] }

        before { admin.stubs(:describe_consumer_groups).with { |*args| describe_calls << args } }

        it "raises before describing any consumer group" do
          assert_raises(Karafka::Errors::InvalidArgumentError) { descriptions }
          assert_empty describe_calls
        end
      end
    end

    context "when the same UTF-8 non-ASCII id is requested in UTF-8 and in BINARY" do
      let(:non_ascii_id) { "#{SecureRandom.uuid}-zażółć" }
      let(:group_ids) { [non_ascii_id, non_ascii_id.b, group_id] }
      let(:instance_stubbed) { false }

      it "describes it once and returns it in UTF-8 for each request" do
        assert_equal(
          [non_ascii_id, non_ascii_id, group_id],
          descriptions.map { |group| group[:group_id] }
        )
        assert_equal(%i[dead dead dead], descriptions.map { |group| group[:state] })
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

      before { admin.stubs(:describe_consumer_groups).returns(group_report(group)) }

      it "returns the consumer group with a symbol state and its members" do
        assert_equal(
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
          ],
          descriptions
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

      before { admin.stubs(:describe_consumer_groups).returns(group_report(group)) }

      it "returns them as UTF-8" do
        assert_equal group_id, description[:group_id]
        assert_equal(
          { id: 1, host: "127.0.0.1", port: 9092, rack: "rack-ąę" },
          description[:coordinator]
        )
        assert_equal(
          {
            member_id: "m-ąę",
            client_id: "c-ąę",
            group_instance_id: "i-ąę",
            host: "/127.0.0.1",
            assignment: { "t1" => [0, 1] },
            target_assignment: { "t2" => [2] }
          },
          member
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

        assert_equal [Encoding::UTF_8], strings.map(&:encoding).uniq
      end
    end

    context "when the consumer group has no coordinator" do
      before do
        admin
          .stubs(:describe_consumer_groups)
          .returns(group_report(described_group(group_id).merge(coordinator: nil)))
      end

      it { assert_nil descriptions.first[:coordinator] }
    end

    context "when mapping the librdkafka numeric types" do
      let(:group_ids) { %w[g-consumer g-unknown g-weird] }

      before do
        admin
          .stubs(:describe_consumer_groups)
          .returns(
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
        assert_equal(%i[consumer unknown unknown], descriptions.map { |group| group[:type] })
      end
    end

    context "when the broker returns the consumer groups in a different order" do
      let(:group_ids) { %w[g1 g2] }

      before do
        admin
          .stubs(:describe_consumer_groups)
          .returns(group_report(described_group("g2"), described_group("g1")))
      end

      it "returns them in the requested order" do
        assert_equal(%w[g1 g2], descriptions.map { |group| group[:group_id] })
      end
    end

    context "when a consumer group could not be described" do
      let(:error) { Rdkafka::RdkafkaError.new(-1) }
      let(:describe_calls) { [] }

      before do
        admin
          .stubs(:describe_consumer_groups)
          .with { |*args| describe_calls << args }
          .returns(group_report({ group_id: group_id, error: error }))
      end

      it "raises the consumer group error without retrying" do
        assert_same error, assert_raises(Rdkafka::RdkafkaError) { descriptions }
        assert_equal 1, describe_calls.size
      end
    end

    context "when a coordinator is not ready yet and then becomes ready" do
      let(:group_ids) { %w[g1 g2] }
      let(:describe_calls) { [] }

      before do
        admin
          .stubs(:describe_consumer_groups)
          .with { |*args| describe_calls << args }
          .returns(
            group_report(described_group("g1"), { group_id: "g2", error: not_ready_error }),
            group_report({ group_id: "g2", error: not_ready_error }),
            group_report(described_group("g2"))
          )
      end

      it "retries only the not ready consumer groups within one admin client" do
        assert_equal(%w[g1 g2], descriptions.map { |group| group[:group_id] })
        assert_equal 1, describe_calls.count([%w[g1 g2]])
        assert_equal 2, describe_calls.count([%w[g2]])
        assert_equal 1, with_admin_calls.size
      end
    end

    context "when a coordinator does not become ready in time" do
      before do
        admin
          .stubs(:describe_consumer_groups)
          .returns(group_report({ group_id: group_id, error: not_ready_error }))
        described_class.stubs(:max_retries_duration).returns(0)
      end

      it "raises the coordinator error" do
        assert_same not_ready_error, assert_raises(Rdkafka::RdkafkaError) { descriptions }
      end
    end
  end

  describe "#trigger_rebalance" do
    let(:trigger) { described_class.trigger_rebalance(group_id) }

    let(:group_id) { SecureRandom.uuid }

    context "when consumer group is not in routing" do
      it "expect to raise InvalidArgumentError with proper message" do
        raised = assert_raises(Karafka::Errors::InvalidArgumentError) { trigger }

        assert_match(/not found in routing/, raised.message)
      end
    end

    context "when consumer group is in routing but has no topics" do
      before do
        # Routing rejects a topic-less group at draw time, so drive the guard with a stubbed group
        group = stub(id: group_id, topics: [])
          .responds_like_instance_of(Karafka::Routing::ConsumerGroups::Group)
        routes = [group]
        routes.stubs(consumer_groups: [group])
        Karafka::App.stubs(:routes).returns(routes)
      end

      it "expect to raise InvalidConfigurationError, not its InvalidArgumentError subclass" do
        raised = assert_raises(Karafka::Errors::InvalidConfigurationError) { trigger }

        assert_instance_of(Karafka::Errors::InvalidConfigurationError, raised)
        assert_match(/has no topics/, raised.message)
      end
    end

    # Successful case is tested in integration specs since it requires proper routing setup
  end

  describe "#isolation_level" do
    it "expect to read committed by default" do
      assert_equal(Karafka::Admin::IsolationLevels::READ_COMMITTED, described_class.new.isolation_level)
    end

    it "expect to follow the custom kafka isolation level" do
      admin = described_class.new(kafka: { "isolation.level": "read_uncommitted" })

      assert_equal(Karafka::Admin::IsolationLevels::READ_UNCOMMITTED, admin.isolation_level)
    end
  end

  describe ".isolation_level" do
    it "expect to read committed by default" do
      assert_equal(Karafka::Admin::IsolationLevels::READ_COMMITTED, described_class.isolation_level)
    end
  end
end
