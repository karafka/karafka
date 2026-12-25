# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#inline_insights" do
    context "when we use inline_insights without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.inline_insights.active?
      end
    end

    context "when we use inline_insights with active status" do
      it "expect to use proper active status" do
        topic.inline_insights(true)
        assert_same true, topic.inline_insights.active?
      end
    end

    context "when we use inline_insights multiple times with different values" do
      it "expect to use proper active status" do
        topic.inline_insights(true)
        topic.inline_insights(false)
        assert_same true, topic.inline_insights.active?
      end
    end
  end

  describe "#inline_insights?" do
    context "when active" do
      before { topic.inline_insights(true) }

      it { assert_same true, topic.inline_insights? }
    end

    context "when not active" do
      before { topic.inline_insights(false) }

      it { assert_same false, topic.inline_insights? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.inline_insights.to_h, topic.to_h[:inline_insights] }
  end
end
