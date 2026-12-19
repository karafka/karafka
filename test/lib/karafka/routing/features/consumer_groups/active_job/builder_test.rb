# frozen_string_literal: true

describe_current do
  let(:builder) do
    Karafka::Routing::Builder.new.tap do |builder|
      builder.singleton_class.prepend described_class
    end
  end

  let(:topic) { builder.first.topics.first }

  describe "#active_job_topic" do
    context "when defining AJ without any extra settings" do
      before { builder.active_job_topic(:test) }

      it { assert_equal Karafka::ActiveJob::Consumer, topic.consumer }
      it { assert_same true, topic.active_job? }
    end

    context "when defining AJ with extra settings" do
      before do
        builder.active_job_topic(:test) do
          max_messages 5
        end
      end

      it { assert_equal Karafka::ActiveJob::Consumer, topic.consumer }
      it { assert_same true, topic.active_job? }
      it { assert_equal 5, topic.max_messages }
    end
  end
end
