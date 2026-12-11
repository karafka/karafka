# frozen_string_literal: true

describe_current do
  let(:repartition_topics) { described_class.new }

  describe "#call" do
    let(:existing_topics) do
      [
        { topic_name: "topic_1", partition_count: 1 },
        { topic_name: "topic_2", partition_count: 2 }
      ]
    end

    let(:declaratives_routing_topics) do
      topic1 = Karafka::Declaratives::Topic.new(:topic_1)
      topic1.partitions(3)

      topic2 = Karafka::Declaratives::Topic.new(:topic_2)
      topic2.partitions(2)

      topic3 = Karafka::Declaratives::Topic.new(:topic_3)
      topic3.partitions(1)

      [topic1, topic2, topic3]
    end

    before do
      repartition_topics.stubs(
        existing_topics: existing_topics,
        declaratives_routing_topics: declaratives_routing_topics,
        # Suppress console output
        puts: nil
      )

      Karafka::Admin.stubs(:create_partitions)
    end

    it "repartitions topics that have less partitions than defined and skips the rest" do
      Karafka::Admin.expects(:create_partitions).with("topic_1", 3).once
      Karafka::Admin.expects(:create_partitions).with("topic_2", anything).never
      Karafka::Admin.expects(:create_partitions).with("topic_3", anything).never

      repartition_topics.call
    end

    it "returns true if any topic was repartitioned" do
      assert repartition_topics.call
    end

    context "when no topics need repartitioning" do
      let(:declaratives_routing_topics) do
        topic2 = Karafka::Declaratives::Topic.new(:topic_2)
        topic2.partitions(2)

        [topic2]
      end

      it "does not repartition any topic and returns false" do
        Karafka::Admin.expects(:create_partitions).never

        refute repartition_topics.call
      end
    end

    context "when a topic has configuration unknown to the cluster" do
      before do
        repartition_topics
          .stubs(:unknown_configs)
          .returns(declaratives_routing_topics[2] => { "retention.msx" => "1" })
      end

      it "raises and does not repartition any topic" do
        Karafka::Admin.expects(:create_partitions).never

        assert_raises(Karafka::Errors::CommandValidationError) { repartition_topics.call }
      end
    end
  end
end
