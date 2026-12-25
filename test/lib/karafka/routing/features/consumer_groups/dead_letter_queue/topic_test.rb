# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#dead_letter_queue" do
    context "when we use dead_letter_queue without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.dead_letter_queue.active?
      end
    end

    context "when we use dead_letter_queue with topic name" do
      it "expect to use proper active status" do
        topic.dead_letter_queue(topic: "test")
        assert_same true, topic.dead_letter_queue.active?
      end
    end

    context "when we use dead_letter_queue multiple times with different values" do
      it "expect to use proper active status" do
        topic.dead_letter_queue(topic: "test")
        topic.dead_letter_queue(topic: nil)
        assert_same true, topic.dead_letter_queue.active?
      end
    end

    context "when we use alternative retry count" do
      it "expect to use it" do
        max_retries = 10
        topic.dead_letter_queue(max_retries: max_retries)
        assert_equal max_retries, topic.dead_letter_queue.max_retries
      end
    end
  end

  describe "#dead_letter_queue?" do
    context "when not active" do
      before { topic.dead_letter_queue }

      it { assert_same false, topic.dead_letter_queue? }
    end

    context "when active" do
      before { topic.dead_letter_queue(topic: "test") }

      it { assert_same true, topic.dead_letter_queue? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.dead_letter_queue.to_h, topic.to_h[:dead_letter_queue] }
  end
end
