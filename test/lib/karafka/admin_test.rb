# frozen_string_literal: true

describe_current do
  let(:topic_name) { generate_topic_name }
  let(:calls) { [] }

  # Collects positional and keyword arguments apart, as a braceless hash is not a positional one
  def track(admin_class, method_name)
    admin_class
      .any_instance
      .stubs(method_name)
      .with { |*args, **kwargs| calls << [args, kwargs] }
  end

  # Collects the arguments of `new` and calls the original
  def track_new(admin_class)
    collected = calls

    admin_class.define_singleton_method(:new) do |*args, **kwargs|
      collected << [args, kwargs]
      super(*args, **kwargs)
    end
  end

  describe "#create_topic" do
    it "delegates to Admin::Topics#create" do
      track(Karafka::Admin::Topics, :create)

      described_class.create_topic(topic_name, 2, 1)

      assert_equal [[[topic_name, 2, 1], {}]], calls
    end

    it "passes through topic_config parameter" do
      config = { "cleanup.policy" => "compact" }
      track(Karafka::Admin::Topics, :create)

      described_class.create_topic(topic_name, 2, 1, config)

      assert_equal [[[topic_name, 2, 1, config], {}]], calls
    end

    it "passes through topic_config given without braces" do
      track(Karafka::Admin::Topics, :create)

      described_class.create_topic(topic_name, 2, 1, "cleanup.policy" => "compact")

      assert_equal [[[topic_name, 2, 1], { "cleanup.policy" => "compact" }]], calls
    end

    it "passes through validate_only and the admin timeouts" do
      track(Karafka::Admin::Topics, :create)

      described_class.create_topic(
        topic_name,
        2,
        1,
        validate_only: true,
        operation_timeout: 1_000,
        request_timeout: 2_000
      )

      assert_equal(
        [
          [
            [topic_name, 2, 1],
            { validate_only: true, operation_timeout: 1_000, request_timeout: 2_000 }
          ]
        ],
        calls
      )
    end
  end

  describe "#delete_topic" do
    it "delegates to Admin::Topics#delete" do
      track(Karafka::Admin::Topics, :delete)

      described_class.delete_topic(topic_name)

      assert_equal [[[topic_name], {}]], calls
    end
  end

  describe "#read_topic" do
    let(:partition) { 0 }
    let(:count) { 1 }
    let(:offset) { -1 }
    let(:settings) { {} }

    it "delegates to Admin::Topics#read with all parameters" do
      track(Karafka::Admin::Topics, :read)

      described_class.read_topic(topic_name, partition, count, offset, settings)

      assert_equal [[[topic_name, partition, count, offset, settings], {}]], calls
    end

    it "delegates to Admin::Topics#read without the optional parameters" do
      track(Karafka::Admin::Topics, :read)

      described_class.read_topic(topic_name, partition, count)

      assert_equal [[[topic_name, partition, count], {}]], calls
    end
  end

  describe "#create_partitions" do
    let(:partitions) { 7 }

    it "delegates to Admin::Topics#create_partitions" do
      track(Karafka::Admin::Topics, :create_partitions)

      described_class.create_partitions(topic_name, partitions)

      assert_equal [[[topic_name, partitions], {}]], calls
    end

    it "passes through validate_only and the admin timeouts" do
      track(Karafka::Admin::Topics, :create_partitions)

      described_class.create_partitions(
        topic_name,
        partitions,
        validate_only: true,
        operation_timeout: 1_000,
        request_timeout: 2_000
      )

      assert_equal(
        [
          [
            [topic_name, partitions],
            { validate_only: true, operation_timeout: 1_000, request_timeout: 2_000 }
          ]
        ],
        calls
      )
    end
  end

  describe "#topic_info" do
    it "delegates to Admin::Topics#info" do
      track(Karafka::Admin::Topics, :info)

      described_class.topic_info(topic_name)

      assert_equal [[[topic_name], {}]], calls
    end
  end

  describe "#read_watermark_offsets" do
    let(:partition) { 0 }
    let(:topics_with_partitions) { { topic_name => [0, 1] } }

    context "when called with topic and partition" do
      it "delegates to Admin::Topics#read_watermark_offsets" do
        track(Karafka::Admin::Topics, :read_watermark_offsets)

        described_class.read_watermark_offsets(topic_name, partition)

        assert_equal [[[topic_name, partition], {}]], calls
      end
    end

    context "when called with topics hash" do
      it "delegates to Admin::Topics#read_watermark_offsets" do
        track(Karafka::Admin::Topics, :read_watermark_offsets)

        described_class.read_watermark_offsets(topics_with_partitions)

        assert_equal [[[topics_with_partitions], {}]], calls
      end
    end
  end

  describe "#read_partition_offsets" do
    let(:specs) { { topic_name => [{ partition: 0, offset: :earliest }] } }

    it "delegates to Admin::Topics#read_partition_offsets without isolation_level" do
      track(Karafka::Admin::Topics, :read_partition_offsets)

      described_class.read_partition_offsets(specs)

      assert_equal [[[specs], {}]], calls
    end

    it "delegates to Admin::Topics#read_partition_offsets with custom isolation_level" do
      level = Karafka::Admin::IsolationLevels::READ_COMMITTED
      track(Karafka::Admin::Topics, :read_partition_offsets)

      described_class.read_partition_offsets(specs, isolation_level: level)

      assert_equal [[[specs], { isolation_level: level }]], calls
    end
  end

  describe "#isolation_level" do
    let(:level) { Karafka::Admin::IsolationLevels::READ_UNCOMMITTED }
    let(:custom_kafka) { { "isolation.level": "read_uncommitted" } }
    let(:new_calls) { [] }
    let(:consumer_groups) do
      stub(isolation_level: level).responds_like_instance_of(Karafka::Admin::ConsumerGroups)
    end

    before do
      Karafka::Admin::ConsumerGroups
        .stubs(:new)
        .with { |*args| new_calls << args }
        .returns(consumer_groups)
    end

    it "delegates to Admin::ConsumerGroups#isolation_level" do
      assert_equal level, described_class.isolation_level
    end

    it "expect an instance to pass its custom kafka to Admin::ConsumerGroups" do
      assert_equal level, described_class.new(kafka: custom_kafka).isolation_level
      assert_equal [[{ kafka: custom_kafka, external_client: nil }]], new_calls
    end
  end

  describe "#delete_records" do
    let(:specs) { { topic_name => [{ partition: 0, offset: 10 }] } }

    it "delegates to Admin::Topics#delete_records" do
      track(Karafka::Admin::Topics, :delete_records)

      described_class.delete_records(specs)

      assert_equal [[[specs], {}]], calls
    end
  end

  # More specs in the integrations
  describe "#seek_consumer_group" do
    let(:group_id) { SecureRandom.uuid }
    let(:map) { { "topic" => { 0 => 10 } } }

    it "delegates to ConsumerGroups#seek" do
      track(Karafka::Admin::ConsumerGroups, :seek)

      described_class.seek_consumer_group(group_id, map)

      assert_equal [[[group_id, map], {}]], calls
    end
  end

  describe "#copy_consumer_group" do
    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    it "delegates to ConsumerGroups#copy" do
      track(Karafka::Admin::ConsumerGroups, :copy)

      described_class.copy_consumer_group(previous_name, new_name, topics)

      assert_equal [[[previous_name, new_name, topics], {}]], calls
    end
  end

  describe "#rename_consumer_group" do
    let(:previous_name) { rand.to_s }
    let(:new_name) { rand.to_s }
    let(:topics) { [rand.to_s] }

    context "when delete_previous is not specified" do
      it "delegates to ConsumerGroups#rename without delete_previous" do
        track(Karafka::Admin::ConsumerGroups, :rename)

        described_class.rename_consumer_group(previous_name, new_name, topics)

        assert_equal [[[previous_name, new_name, topics], {}]], calls
      end
    end

    context "when delete_previous is specified" do
      it "delegates to ConsumerGroups#rename with specified delete_previous" do
        track(Karafka::Admin::ConsumerGroups, :rename)

        described_class.rename_consumer_group(
          previous_name,
          new_name,
          topics,
          delete_previous: false
        )

        assert_equal [[[previous_name, new_name, topics], { delete_previous: false }]], calls
      end
    end
  end

  describe "#delete_consumer_group" do
    let(:group_id) { SecureRandom.uuid }

    it "delegates to ConsumerGroups#delete" do
      track(Karafka::Admin::ConsumerGroups, :delete)

      described_class.delete_consumer_group(group_id)

      assert_equal [[[group_id], {}]], calls
    end
  end

  describe "#delete_consumer_group_offsets" do
    let(:group_id) { SecureRandom.uuid }
    let(:topics) { { "topic" => [0] } }

    it "delegates to ConsumerGroups#delete_offsets" do
      track(Karafka::Admin::ConsumerGroups, :delete_offsets)

      described_class.delete_consumer_group_offsets(group_id, topics)

      assert_equal [[[group_id, topics], {}]], calls
    end
  end

  describe "#trigger_rebalance" do
    let(:group_id) { SecureRandom.uuid }

    it "delegates to ConsumerGroups#trigger_rebalance" do
      track(Karafka::Admin::ConsumerGroups, :trigger_rebalance)

      described_class.trigger_rebalance(group_id)

      assert_equal [[[group_id], {}]], calls
    end
  end

  describe "#read_lags_with_offsets" do
    let(:groups_with_topics) { { "test_group" => ["test_topic"] } }

    context "when active_topics_only is not specified" do
      it "delegates to ConsumerGroups#read_lags_with_offsets without active_topics_only" do
        track(Karafka::Admin::ConsumerGroups, :read_lags_with_offsets)

        described_class.read_lags_with_offsets(groups_with_topics)

        assert_equal [[[groups_with_topics], {}]], calls
      end
    end

    context "when active_topics_only is specified" do
      it "delegates to ConsumerGroups#read_lags_with_offsets with specified active_topics_only" do
        track(Karafka::Admin::ConsumerGroups, :read_lags_with_offsets)

        described_class.read_lags_with_offsets(groups_with_topics, active_topics_only: false)

        assert_equal [[[groups_with_topics], { active_topics_only: false }]], calls
      end
    end

    context "when groups_with_topics is not specified" do
      it "delegates to ConsumerGroups#read_lags_with_offsets without arguments" do
        track(Karafka::Admin::ConsumerGroups, :read_lags_with_offsets)

        described_class.read_lags_with_offsets

        assert_equal [[[], {}]], calls
      end
    end
  end

  describe "#read_committed_offsets" do
    let(:group_ids) { [SecureRandom.uuid, SecureRandom.uuid] }

    it "delegates to ConsumerGroups#read_committed_offsets" do
      track(Karafka::Admin::ConsumerGroups, :read_committed_offsets)

      described_class.read_committed_offsets(group_ids)

      assert_equal [[group_ids, {}]], calls
    end
  end

  describe "#with_consumer" do
    context "when operating on an external client" do
      let(:admin) { described_class.new(external_client: external_client) }

      let(:external_client) { stub.responds_like_instance_of(Rdkafka::Consumer) }

      it "yields a proxy wrapping the external client" do
        admin.with_consumer do |proxy|
          assert_kind_of Karafka::Connection::Proxy, proxy
          assert_equal external_client, proxy.wrapped
        end
      end

      it "does not wrap an already proxied external client with another proxy level" do
        proxied = Karafka::Connection::Proxy.new(external_client)

        described_class.new(external_client: proxied).with_consumer do |proxy|
          assert_equal external_client, proxy.wrapped
        end
      end

      it "does not manage the external client lifecycle" do
        # Verifying double raises on any unexpected message, so lack of errors proves that no
        # start, unsubscribe or close was invoked on the external client
        admin.with_consumer { nil }
      end

      it "does not manage the external client lifecycle also when the block raises" do
        assert_raises(ArgumentError) { admin.with_consumer { raise ArgumentError } }
      end

      it "ignores provided settings" do
        admin.with_consumer("group.id": "whatever") do |proxy|
          assert_equal external_client, proxy.wrapped
        end
      end

      it "returns the block result" do
        assert_equal 42, admin.with_consumer { 42 }
      end
    end

    context "when the external client is a connection client" do
      let(:admin) { described_class.new(external_client: connection_client) }

      let(:subscription_group) { build(:routing_subscription_group) }
      let(:connection_client) do
        Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true })
      end
      let(:initial_handle) { stub.responds_like_instance_of(Rdkafka::Consumer) }
      let(:rebuilt_handle) { stub.responds_like_instance_of(Rdkafka::Consumer) }

      it "resolves the current handle on each use so it follows the client across resets" do
        connection_client.stubs(:wrapped_kafka).returns(
          Karafka::Connection::Proxy.new(initial_handle),
          Karafka::Connection::Proxy.new(rebuilt_handle)
        )

        admin.with_consumer { |proxy| assert_equal initial_handle, proxy.wrapped }
        admin.with_consumer { |proxy| assert_equal rebuilt_handle, proxy.wrapped }
      end
    end
  end

  describe "#with_admin" do
    context "when the external client is an rdkafka admin instance" do
      let(:admin) { described_class.new(external_client: external_client) }

      let(:external_client) do
        Rdkafka::Config.new(Karafka::App.config.kafka).admin
      end

      after { external_client.close }

      it "yields a proxy wrapping the external admin and leaves it open" do
        admin.with_admin do |proxy|
          assert_kind_of Karafka::Connection::Proxy, proxy
          assert_equal external_client, proxy.wrapped
        end

        assert_same false, external_client.closed?
      end

      it "does not wrap an already proxied external admin with another proxy level" do
        proxied = Karafka::Connection::Proxy.new(external_client)

        described_class.new(external_client: proxied).with_admin do |proxy|
          assert_equal external_client, proxy.wrapped
        end
      end

      it "leaves the external admin open also when the block raises" do
        assert_raises(ArgumentError) { admin.with_admin { raise ArgumentError } }
        assert_same false, external_client.closed?
      end

      it "is not used for consumer-based operations" do
        admin.with_consumer do |proxy|
          refute_equal external_client, proxy.wrapped
        end
      end

      it "serves cluster_info without a dedicated admin instance" do
        # Materialize the external admin and the subject upfront so only operational usage is
        # guarded
        external_client
        admin

        Rdkafka::Config.expects(:new).never

        assert_kind_of Array, admin.cluster_info.topics
      end
    end

    context "when the external client is a consumer" do
      let(:admin) { described_class.new(external_client: external_client) }

      let(:external_client) { stub.responds_like_instance_of(Rdkafka::Consumer) }

      it "is not used and a dedicated admin instance operates" do
        admin.with_admin do |proxy|
          refute_equal external_client, proxy.wrapped
        end
      end
    end
  end

  describe "external client delegations" do
    let(:admin) { described_class.new(external_client: external_client) }

    let(:external_client) { stub.responds_like_instance_of(Rdkafka::Consumer) }

    after do
      [
        Karafka::Admin::ConsumerGroups,
        Karafka::Admin::Topics,
        Karafka::Admin::Replication
      ].each do |admin_class|
        next unless admin_class.singleton_methods(false).include?(:new)

        admin_class.singleton_class.remove_method(:new)
      end
    end

    def assert_carried_over
      assert_equal 1, calls.size

      args, kwargs = calls.first

      assert_equal [], args
      assert_equal %i[external_client kafka], kwargs.keys.sort
      assert_equal({}, kwargs[:kafka])
      assert_same external_client, kwargs[:external_client].wrapped
    end

    it "carries the external client over to consumer groups operations" do
      track_new(Karafka::Admin::ConsumerGroups)
      Karafka::Admin::ConsumerGroups.any_instance.stubs(:read_lags_with_offsets)

      admin.read_lags_with_offsets

      assert_carried_over
    end

    it "carries the external client over to topics operations" do
      track_new(Karafka::Admin::Topics)
      Karafka::Admin::Topics.any_instance.stubs(:info)

      admin.topic_info(topic_name)

      assert_carried_over
    end

    it "carries the external client over to replication planning" do
      track_new(Karafka::Admin::Replication)
      Karafka::Admin::Replication.any_instance.stubs(:plan)

      admin.plan_topic_replication(topic: topic_name, replication_factor: 2)

      assert_carried_over
    end
  end

  describe "#with_re_wait" do
    let(:admin) { described_class.new }

    let(:handler) { -> {} }

    before do
      described_class.stubs(retry_backoff: 10, max_retries_duration: 200)
    end

    context "when the handler finishes and the breaker is satisfied" do
      it "returns" do
        admin.send(:with_re_wait, handler, -> { true })
      end
    end

    context "when the handler finishes but the result never becomes visible" do
      it "raises instead of retrying forever" do
        assert_raises(Karafka::Errors::ResultNotVisibleError) { admin.send(:with_re_wait, handler, -> { false }) }
      end
    end

    context "when the handler times out and the result never becomes visible" do
      let(:handler) { -> { raise Rdkafka::AbstractHandle::WaitTimeoutError } }

      it "raises after the retries duration" do
        assert_raises(Karafka::Errors::ResultNotVisibleError) { admin.send(:with_re_wait, handler, -> { false }) }
      end
    end
  end

  describe "#close" do
    let(:admin) { described_class.new }

    it "responds to close" do
      assert_respond_to admin, :close
    end

    it "returns nil" do
      assert_nil admin.close
    end

    it "can be called multiple times without error" do
      3.times { admin.close }
    end
  end

  describe "#describe_cluster" do
    let(:cluster) { described_class.describe_cluster }

    it "returns the cluster id, controller and brokers" do
      assert_kind_of String, cluster[:cluster_id]
      assert_empty %i[id host port rack] - cluster[:controller].keys
      refute_empty cluster[:brokers]
      assert_includes cluster[:brokers].map { |broker| broker[:id] }, cluster[:controller][:id]
    end

    it { assert_nil cluster[:authorized_operations] }

    context "when authorized operations are requested" do
      let(:cluster) { described_class.describe_cluster(include_authorized_operations: true) }

      it "returns them as symbols" do
        assert_includes cluster[:authorized_operations], :describe
        assert_equal [Symbol], cluster[:authorized_operations].map(&:class).uniq
      end
    end
  end

  describe "#describe_topics" do
    it "delegates to Admin::Topics#describe" do
      track(Karafka::Admin::Topics, :describe)

      described_class.describe_topics([topic_name])

      assert_equal [[[topic_name], { include_authorized_operations: false }]], calls
    end
  end
end
