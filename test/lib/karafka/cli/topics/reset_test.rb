# frozen_string_literal: true

describe_current do
  let(:reset_topics) { described_class.new }

  describe "#call" do
    let(:topics_delete) do
      stub(call: true).responds_like_instance_of(Karafka::Cli::Topics::Delete)
    end

    let(:topics_create) do
      stub(call: true).responds_like_instance_of(Karafka::Cli::Topics::Create)
    end

    before do
      Karafka::Cli::Topics::Delete.stubs(:new).returns(topics_delete)
      Karafka::Cli::Topics::Create.stubs(:new).returns(topics_create)

      reset_topics.stubs(:wait) # Stubbing the wait method to prevent delays in tests
    end

    it "calls the delete and create operations in sequence with a wait in between" do
      Karafka::Cli::Topics::Delete.expects(:new).once.returns(topics_delete)
      topics_delete.expects(:call).once.returns(true)
      reset_topics.expects(:wait).once
      Karafka::Cli::Topics::Create.expects(:new).once.returns(topics_create)
      topics_create.expects(:call).once.returns(true)

      assert_same true, reset_topics.call
    end

    context "when a topic has configuration unknown to the cluster" do
      before do
        topic = stub(name: "topic").responds_like_instance_of(Karafka::Declaratives::Topic)

        reset_topics
          .stubs(:unknown_configs)
          .returns(topic => { "x" => "1" })
        reset_topics.stubs(:puts)
      end

      it "raises and does not delete or create any topics" do
        Karafka::Cli::Topics::Delete.expects(:new).never
        Karafka::Cli::Topics::Create.expects(:new).never

        assert_raises(Karafka::Errors::CommandValidationError) { reset_topics.call }
      end
    end
  end
end
