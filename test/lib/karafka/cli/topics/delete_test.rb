# frozen_string_literal: true

describe_current do
  let(:delete_topics) { described_class.new }

  describe "#call" do
    let(:declaratives_routing_topics) do
      Array.new(2) do |index|
        declaratives = stub(details: {}).responds_like_instance_of(Karafka::Declaratives::Topic)

        stub(
          name: "topic_#{index}",
          # Assuming the class and namespace for declaratives setup as before
          declaratives: declaratives
        )
      end
    end

    let(:existing_topics_names) { %w[existing_topic] }
    let(:deleted_topics) { [] }

    before do
      delete_topics.stubs(
        declaratives_routing_topics: declaratives_routing_topics,
        existing_topics_names: existing_topics_names,
        # Suppress console output
        puts: nil
      )

      Karafka::Admin.stubs(:delete_topic).with { |name| deleted_topics << name }
    end

    context "when all topics exist" do
      let(:existing_topics_names) { %w[topic_0 topic_1] }

      it "deletes all topics and returns true" do
        assert delete_topics.call
        assert_equal 2, deleted_topics.size
      end
    end

    context "when some topics do not exist" do
      let(:existing_topics_names) { %w[topic_0] }

      it "deletes existing topics, skips non-existing ones, and returns true" do
        assert delete_topics.call
        assert_equal 1, deleted_topics.count("topic_0")
      end
    end

    context "when no topics exist" do
      let(:existing_topics_names) { [] }

      it "does not delete any topics and returns false" do
        Karafka::Admin.expects(:delete_topic).never

        refute delete_topics.call
      end
    end

    context "when a topic has configuration unknown to the cluster" do
      let(:existing_topics_names) { %w[topic_0 topic_1] }

      before do
        delete_topics
          .stubs(:unknown_configs)
          .returns(declaratives_routing_topics[1] => { "retention.msx" => "1" })
      end

      it "raises and does not delete any topics" do
        Karafka::Admin.expects(:delete_topic).never

        assert_raises(Karafka::Errors::CommandValidationError) { delete_topics.call }
      end
    end
  end
end
