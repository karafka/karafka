# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#active_job" do
    context "when we use active_job without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.active_job.active?
      end
    end

    context "when we use active_job with active status" do
      it "expect to use proper active status" do
        topic.active_job(true)
        assert_same true, topic.active_job.active?
      end
    end

    context "when we use active_job multiple times with different values" do
      it "expect to use proper active status" do
        topic.active_job(true)
        topic.active_job(false)
        assert_same true, topic.active_job.active?
      end
    end
  end

  describe "#active_job?" do
    context "when active" do
      before { topic.active_job(true) }

      it { assert_same true, topic.active_job? }
    end

    context "when not active" do
      before { topic.active_job(false) }

      it { assert_same false, topic.active_job? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.active_job.to_h, topic.to_h[:active_job] }
  end
end
