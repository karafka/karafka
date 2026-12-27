# frozen_string_literal: true

describe_current do
  let(:topics) { described_class.new([]) }

  let(:topic) { build(:routing_topic) }

  describe "#empty?" do
    context "when it is a new topics group" do
      it { assert_same true, topics.empty? }
    end

    context "when there are some topics" do
      before { topics << topic }

      it { assert_same false, topics.empty? }
    end
  end

  describe "#last" do
    context "when there are no topics" do
      it { assert_nil topics.last }
    end

    context "when there are some topics" do
      before { topics << topic }

      it { assert_equal topic, topics.last }
    end
  end

  describe "#size" do
    context "when there are no topics" do
      it { assert_equal 0, topics.size }
    end

    context "when there are some topics" do
      before { topics << topic }

      it { assert_equal 1, topics.size }
    end
  end

  describe "#delete_if?" do
    before { topics << topic }

    it do
      count = topics.count
      topics.delete_if { true }

      refute_equal count, topics.count
    end
  end

  describe "#each" do
    before { topics << topic }

    it do
      yielded = []
      topics.each { |*args| yielded << args }

      assert_equal [[topic]], yielded
    end
  end

  describe "#find" do
    before { topics << topic }

    context "when topic with given name exists" do
      it { assert_equal topic, topics.find(topic.name) }
    end

    context "when topic with given name does not exist" do
      it "expect to raise an exception as this should never happen" do
        error = assert_raises(Karafka::Errors::TopicNotFoundError) { topics.find("na") }
        assert_equal "na", error.message
      end
    end
  end

  describe "#<< (copy-on-write)" do
    let(:topic2) { build(:routing_topic) }

    before { topics << topic }

    it { assert_same topics, topics << topic2 }

    # Pattern discovery appends at runtime while another thread iterates this collection. Copy-on-
    # write means an in-flight iteration keeps traversing its original snapshot, so a concurrent
    # append can never produce a torn read - here we append mid-`#each` and the running iteration
    # must not pick up the new topic.
    it "does not disturb an in-flight iteration when a topic is appended" do
      seen = []

      topics.each do |yielded|
        seen << yielded
        topics << topic2 if seen.size == 1
      end

      assert_equal [topic], seen
    end

    it "still reflects the appended topic for subsequent reads" do
      topics << topic2
      assert_equal [topic, topic2], topics.to_a
    end
  end
end
