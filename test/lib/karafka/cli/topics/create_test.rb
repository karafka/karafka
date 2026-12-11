# frozen_string_literal: true

describe_current do
  let(:create_topics) { described_class.new }

  describe "#call" do
    let(:declaratives_routing_topics) do
      Array.new(2) do |index|
        declaratives = stub(
          partitions: 1,
          replication_factor: 1,
          details: {}
        ).responds_like_instance_of(Karafka::Declaratives::Topic)

        stub(
          name: "topic_#{index}",
          declaratives: declaratives
        )
      end
    end

    let(:existing_topics_names) { ["existing_topic"] }
    let(:created_topics) { [] }

    before do
      create_topics.stubs(
        declaratives_routing_topics: declaratives_routing_topics,
        existing_topics_names: existing_topics_names,
        # Suppress console output
        puts: nil
      )

      Karafka::Admin.stubs(:create_topic).with { |*args| created_topics << args }
    end

    context "when all topics already exist" do
      before do
        create_topics
          .stubs(:existing_topics_names)
          .returns(%w[topic_0 topic_1])
      end

      it "does not create any topics and returns false" do
        Karafka::Admin.expects(:create_topic).never

        refute create_topics.call
      end
    end

    context "when some topics do not exist" do
      it "creates only the non-existing topics and returns true" do
        assert create_topics.call
        assert_equal 1, created_topics.count { |args| args.first == "topic_1" && args.size == 4 }
      end
    end

    context "when no topics exist" do
      let(:existing_topics_names) { [] }

      it "creates all topics and returns true" do
        assert create_topics.call
        assert_equal 2, created_topics.size
      end
    end

    context "when a topic has configuration unknown to the cluster" do
      before do
        create_topics
          .stubs(:unknown_configs)
          .returns(declaratives_routing_topics[1] => { "retention.msx" => "1" })
      end

      it "raises and does not create any topics" do
        Karafka::Admin.expects(:create_topic).never

        assert_raises(Karafka::Errors::CommandValidationError) { create_topics.call }
      end
    end

    context "when describing a declared topic configuration is not allowed" do
      let(:existing_topics_names) { %w[topic_0] }
      let(:error) { Rdkafka::RdkafkaError.new(Rdkafka::Bindings::RD_KAFKA_RESP_ERR__FATAL) }

      before do
        declaratives_routing_topics[0]
          .declaratives
          .stubs(:details)
          .returns("retention.ms": 1)
        error.stubs(:code).returns(:topic_authorization_failed)
        Karafka::Admin::Configs.stubs(:describe).raises(error)
      end

      it "raises a validation error and does not create any topics" do
        Karafka::Admin.expects(:create_topic).never

        assert_raises(Karafka::Errors::CommandValidationError) { create_topics.call }
      end
    end
  end
end
