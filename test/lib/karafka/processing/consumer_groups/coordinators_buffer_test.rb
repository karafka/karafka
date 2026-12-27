# frozen_string_literal: true

describe_current do
  let(:buffer) { described_class.new(topics) }
  let(:topics) { create(:routing_topics) }
  let(:topic) { topics.first }
  let(:topic_name) { topic.name }

  describe "#find_or_create" do
    context "when coordinator did not exist" do
      it "expect to create one" do
        assert_kind_of(
          Karafka::Processing::ConsumerGroups::Coordinator,
          buffer.find_or_create(topic_name, 1)
        )
      end
    end

    context "when coordinator did exist" do
      let(:existing) { buffer.find_or_create(topic_name, 1) }

      before { existing }

      it "expect to use instance we already have" do
        assert_equal existing, buffer.find_or_create(topic_name, 1)
      end
    end
  end

  describe "#resume" do
    context "when nothing to resume" do
      it do
        yields = []
        buffer.resume { |*args| yields << args }

        assert_empty yields
      end
    end

    context "when partition to resume" do
      let(:existing) { buffer.find_or_create(topic_name, 1) }

      before do
        existing.pause_tracker.pause
        existing.pause_tracker.expire
      end

      it "expect to delegate to pauses manager" do
        yields = []
        buffer.resume { |*args| yields << args }

        assert_equal [[topic, 1]], yields
      end
    end
  end

  describe "#revoke" do
    let(:existing) { buffer.find_or_create(topic_name, 1) }

    context "when revoking the last partition of a topic" do
      before do
        existing
        buffer.revoke(topic_name, 1)
      end

      it "expect to remove coordinator" do
        refute_equal existing, buffer.find_or_create(topic_name, 1)
      end

      it "expect to drop the topic entry entirely" do
        coordinators = buffer.instance_variable_get(:@coordinators)

        assert_same false, coordinators.key?(topic_name)
      end
    end

    context "when the topic has other partitions left" do
      let(:other) { buffer.find_or_create(topic_name, 2) }

      before do
        existing
        other
        buffer.revoke(topic_name, 1)
      end

      it "expect to keep only the remaining partition under the topic" do
        coordinators = buffer.instance_variable_get(:@coordinators)

        assert_equal({ 2 => other }, coordinators[topic_name])
      end
    end

    context "when revoking an unknown topic" do
      before { buffer.revoke("unknown-topic", 1) }

      it "expect not to create any entry for it" do
        coordinators = buffer.instance_variable_get(:@coordinators)

        assert_same false, coordinators.key?("unknown-topic")
      end
    end

    context "when revoking an unknown partition of a known topic" do
      before do
        existing
        buffer.revoke(topic_name, 999)
      end

      it "expect to leave the existing partition untouched" do
        coordinators = buffer.instance_variable_get(:@coordinators)

        assert_equal({ 1 => existing }, coordinators[topic_name])
      end
    end
  end
end
