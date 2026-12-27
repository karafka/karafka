# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#manual_offset_management" do
    context "when we use manual_offset_management without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.manual_offset_management.active?
      end
    end

    context "when we use manual_offset_management with active status" do
      it "expect to use proper active status" do
        topic.manual_offset_management(true)
        assert_same true, topic.manual_offset_management.active?
      end
    end

    context "when we use manual_offset_management multiple times with different values" do
      it "expect to use proper active status" do
        topic.manual_offset_management(true)
        topic.manual_offset_management(false)
        assert_same true, topic.manual_offset_management.active?
      end
    end
  end

  describe "#manual_offset_management?" do
    context "when active" do
      before { topic.manual_offset_management(true) }

      it { assert_same true, topic.manual_offset_management? }
    end

    context "when not active" do
      before { topic.manual_offset_management(false) }

      it { assert_same false, topic.manual_offset_management? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.manual_offset_management.to_h, topic.to_h[:manual_offset_management] }
  end
end
