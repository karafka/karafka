# frozen_string_literal: true

describe_current do
  let(:reset_topics) { described_class.new }

  describe "#call" do
    let(:topics_delete) { stub.responds_like_instance_of(Karafka::Cli::Topics::Delete) }
    let(:topics_create) { stub.responds_like_instance_of(Karafka::Cli::Topics::Create) }
    let(:calls) { [] }

    before do
      Karafka::Cli::Topics::Delete.stubs(:new).with { calls << :delete_new }.returns(topics_delete)
      Karafka::Cli::Topics::Create.stubs(:new).with { calls << :create_new }.returns(topics_create)
      topics_delete.stubs(:call).with { calls << :delete_call }.returns(true)
      topics_create.stubs(:call).with { calls << :create_call }.returns(true)

      # Stubbing the wait method to prevent delays in tests
      reset_topics.stubs(:wait).with { calls << :wait }
    end

    it "calls the delete and create operations in sequence with a wait in between" do
      assert_same true, reset_topics.call

      %i[delete_new delete_call wait create_new create_call].each do |call|
        assert_equal 1, calls.count(call)
      end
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
