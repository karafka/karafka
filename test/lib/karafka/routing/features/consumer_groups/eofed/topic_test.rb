# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#eofed" do
    context "when we use eofed without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.eofed.active?
      end
    end

    context "when we use eofed with active status" do
      it "expect to use proper active status" do
        topic.eofed(true)
        assert_same true, topic.eofed.active?
      end
    end

    context "when we use eofed multiple times with different values" do
      it "expect to use proper active status" do
        topic.eofed(true)
        topic.eofed(false)
        assert_same true, topic.eofed.active?
      end
    end
  end

  describe "#eofed?" do
    context "when active" do
      before { topic.eofed(true) }

      it { assert_same true, topic.eofed? }
    end

    context "when not active" do
      before { topic.eofed(false) }

      it { assert_same false, topic.eofed? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.eofed.to_h, topic.to_h[:eofed] }
  end
end
