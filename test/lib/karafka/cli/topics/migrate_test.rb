# frozen_string_literal: true

describe_current do
  let(:migrate_topics) { described_class.new }

  describe "#call" do
    let(:topics_create) do
      stub(call: false).responds_like_instance_of(Karafka::Cli::Topics::Create)
    end

    let(:topics_repartition) do
      stub(call: false).responds_like_instance_of(Karafka::Cli::Topics::Repartition)
    end

    let(:topics_align) do
      stub(call: false).responds_like_instance_of(Karafka::Cli::Topics::Align)
    end

    before do
      Karafka::Cli::Topics::Create.stubs(:new).returns(topics_create)
      Karafka::Cli::Topics::Repartition.stubs(:new).returns(topics_repartition)
      Karafka::Cli::Topics::Align.stubs(:new).returns(topics_align)

      migrate_topics.stubs(:wait) # Stubbing the wait method to prevent delays in tests
    end

    context "when no operations make changes" do
      it "returns false indicating no changes were applied" do
        refute migrate_topics.call
      end
    end

    context "when only Create makes changes" do
      before do
        topics_create.stubs(:call).returns(true)
      end

      it "returns true and waits once" do
        migrate_topics.expects(:wait).once

        assert migrate_topics.call
      end
    end

    context "when Create and Repartition make changes" do
      before do
        topics_create.stubs(:call).returns(true)
        topics_repartition.stubs(:call).returns(true)
      end

      it "returns true and waits twice" do
        migrate_topics.expects(:wait).twice

        assert migrate_topics.call
      end
    end

    context "when all operations make changes" do
      before do
        topics_create.stubs(:call).returns(true)
        topics_repartition.stubs(:call).returns(true)
        topics_align.stubs(:call).returns(true)
      end

      it "returns true and waits twice (no wait after the last operation)" do
        migrate_topics.expects(:wait).twice

        assert migrate_topics.call
      end
    end
  end
end
