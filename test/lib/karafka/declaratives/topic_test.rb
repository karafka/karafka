# frozen_string_literal: true

describe Karafka::Declaratives::Topic do
  let(:topic) { described_class.new(:orders) }

  describe "#name" do
    it { assert_equal "orders", topic.name }
  end

  describe "#active / #active?" do
    it "defaults to true" do
      assert_same true, topic.active?
      assert_same true, topic.active
    end

    context "when set to false via DSL method" do
      before { topic.active(false) }

      it { assert_same false, topic.active? }
    end

    context "when set via writer" do
      before { topic.active = false }

      it { assert_same false, topic.active? }
    end
  end

  describe "#partitions" do
    it "defaults to 1" do
      assert_equal 1, topic.partitions
    end

    context "when set via DSL method" do
      before { topic.partitions(10) }

      it { assert_equal 10, topic.partitions }
    end

    context "when set via writer" do
      before { topic.partitions = 20 }

      it { assert_equal 20, topic.partitions }
    end
  end

  describe "#replication_factor" do
    it "defaults to 1" do
      assert_equal 1, topic.replication_factor
    end

    context "when set via DSL method" do
      before { topic.replication_factor(3) }

      it { assert_equal 3, topic.replication_factor }
    end

    context "when set via writer" do
      before { topic.replication_factor = 5 }

      it { assert_equal 5, topic.replication_factor }
    end
  end

  describe "#config / #details" do
    it "defaults to empty hash" do
      assert_equal({}, topic.details)
    end

    context "when setting config entries" do
      before { topic.config("retention.ms": 604_800_000) }

      it { assert_equal({ "retention.ms": 604_800_000 }, topic.details) }
    end

    context "when setting config entries with string keys" do
      before { topic.config("cleanup.policy" => "delete") }

      it { assert_equal({ "cleanup.policy": "delete" }, topic.details) }
    end

    context "when merging multiple config calls" do
      before do
        topic.config("retention.ms": 604_800_000)
        topic.config("cleanup.policy": "delete")
      end

      it "merges both entries" do
        assert_equal(
          { "retention.ms": 604_800_000, "cleanup.policy": "delete" },
          topic.details
        )
      end
    end
  end

  describe "#declaratives" do
    it "returns self for backwards compatibility" do
      assert_same topic, topic.declaratives
    end
  end

  describe "#bootstrap_servers" do
    it "defaults to nil" do
      assert_nil topic.bootstrap_servers
    end

    context "when set" do
      before { topic.bootstrap_servers = "kafka1:9092" }

      it { assert_equal "kafka1:9092", topic.bootstrap_servers }
    end

    context "when set via the DSL" do
      before { topic.bootstrap_servers("kafka2:9092") }

      it { assert_equal "kafka2:9092", topic.bootstrap_servers }
    end
  end

  describe "#to_h" do
    before do
      topic.partitions(10)
      topic.replication_factor(3)
      topic.config("retention.ms": 604_800_000)
    end

    it "returns a hash with all attributes" do
      assert_equal(
        {
          active: true,
          partitions: 10,
          replication_factor: 3,
          details: { "retention.ms": 604_800_000 },
          bootstrap_servers: nil
        },
        topic.to_h
      )
    end
  end
end
