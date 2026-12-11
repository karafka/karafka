# frozen_string_literal: true

describe_current do
  let(:unknown_configs) { described_class.new(declaratives_topics, existing_topics_names) }

  let(:existing_topics_names) { [existing_topic.name] }
  let(:declaratives_topics) { [existing_topic] }
  let(:existing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }

  before { Karafka::Admin.create_topic(existing_topic.name, 1, 1) }

  context "when an existing topic has only configs the cluster knows" do
    before { existing_topic.details = { "retention.ms": 86_400_000, "log.retention.bytes": 1_000 } }

    it { assert_equal({}, unknown_configs.call) }
  end

  context "when an existing topic has configs the cluster does not know" do
    before { existing_topic.details = { "retention.ms": 86_400_000, "retention.msx": 86_400_000 } }

    it "expect to return only the unknown configs, as strings" do
      assert_equal({ existing_topic => { "retention.msx" => "86400000" } }, unknown_configs.call)
    end
  end

  context "when a topic with unknown configs does not exist in the cluster" do
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [existing_topic, missing_topic] }

    before { missing_topic.details = { "retention.ms": 1, "retention.msx": 1 } }

    it { assert_equal({ missing_topic => { "retention.msx" => "1" } }, unknown_configs.call) }
  end

  context "when only topics that do not exist in the cluster are declared" do
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [missing_topic] }

    before { missing_topic.details = { "retention.ms": 1, "retention.msx": 1 } }

    it { assert_equal({ missing_topic => { "retention.msx" => "1" } }, unknown_configs.call) }
  end

  context "when a topic that does not exist in the cluster uses a synonym config name" do
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [existing_topic, missing_topic] }

    before do
      existing_topic.details = { "log.retention.bytes": 1_000 }
      missing_topic.details = { "retention.ms": 1, "log.retention.bytes": 1_000 }
    end

    it "expect to report the synonym only for the topic that would be created" do
      assert_equal({ missing_topic => { "log.retention.bytes" => "1000" } }, unknown_configs.call)
    end
  end

  context "when an existing topic uses a synonym config name and is checked as new" do
    let(:unknown_configs) do
      described_class.new(declaratives_topics, existing_topics_names, as_new: true)
    end

    before { existing_topic.details = { "retention.ms": 1, "log.retention.bytes": 1_000 } }

    it { assert_equal({ existing_topic => { "log.retention.bytes" => "1000" } }, unknown_configs.call) }
  end

  context "when only new topics are declared and describing another topic is not allowed" do
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [missing_topic] }
    # Topic authorization failed
    let(:error) { Rdkafka::RdkafkaError.new(29) }
    let(:new_topics_configs) do
      stub.responds_like_instance_of(Karafka::Cli::Topics::Cluster::NewTopicsConfigs)
    end

    before do
      missing_topic.details = { "retention.ms": 1, "retention.msx": 1 }
      Karafka::Admin::Configs.stubs(:describe).raises(error)
    end

    it { assert_equal({ missing_topic => { "retention.msx" => "1" } }, unknown_configs.call) }

    it "expect not to create the topic" do
      unknown_configs.call
      topics_names = Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] }
      refute_includes topics_names, missing_topic.name
    end

    context "when validating the creation of topics is not allowed either" do
      before do
        Karafka::Cli::Topics::Cluster::NewTopicsConfigs.stubs(:new).returns(new_topics_configs)

        new_topics_configs.stubs(:unknown).raises(error)
      end

      it { assert_equal({}, unknown_configs.call) }
    end

    context "when we are not allowed to create only one of the topics" do
      let(:denied_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
      let(:declaratives_topics) { [denied_topic, missing_topic] }

      before do
        denied_topic.details = { "retention.ms": 1 }

        denied_name = denied_topic.name
        denied_error = error
        admin = Karafka::Admin.new

        # Mocha has no call-through, so only the denied topic create raises on the real admin
        admin.define_singleton_method(:with_admin) do |&block|
          super() do |proxy|
            proxy.define_singleton_method(:create_topic) do |name, *args, **kwargs|
              raise denied_error if name == denied_name

              super(name, *args, **kwargs)
            end

            block.call(proxy)
          end
        end

        Karafka::Admin.stubs(:new).returns(admin)
      end

      it { assert_equal({ missing_topic => { "retention.msx" => "1" } }, unknown_configs.call) }
    end

    context "when validating the creation of topics fails for a different reason" do
      let(:other_error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before do
        Karafka::Cli::Topics::Cluster::NewTopicsConfigs.stubs(:new).returns(new_topics_configs)

        new_topics_configs.stubs(:unknown).raises(other_error)
      end

      it { assert_same other_error, assert_raises(Rdkafka::RdkafkaError) { unknown_configs.call } }
    end
  end

  context "when describing another topic fails for a different reason" do
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [missing_topic] }
    let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

    before do
      missing_topic.details = { "retention.msx": 1 }
      Karafka::Admin::Configs.stubs(:describe).raises(error)
    end

    it { assert_same error, assert_raises(Rdkafka::RdkafkaError) { unknown_configs.call } }
  end

  context "when the cluster has no topics" do
    let(:existing_topics_names) { [] }
    let(:missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:other_missing_topic) { Karafka::Declaratives::Topic.new(generate_topic_name) }
    let(:declaratives_topics) { [missing_topic, other_missing_topic] }

    before do
      missing_topic.details = { "retention.ms": 1, "retention.msx": 1, "log.retention.bytes": 1 }
      other_missing_topic.details = { "retention.ms": 1 }
    end

    it "expect to report unknown configs and synonyms of the topics that would be created" do
      assert_equal(
        { missing_topic => { "retention.msx" => "1", "log.retention.bytes" => "1" } },
        unknown_configs.call
      )
    end
  end

  context "when no existing topic has configs" do
    it { assert_equal({}, unknown_configs.call) }
  end
end
