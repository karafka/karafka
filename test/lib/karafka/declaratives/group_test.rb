# frozen_string_literal: true

describe_current do
  let(:group) { described_class.new(:orders_app, :consumer) }

  describe "#initialize" do
    it "stores the name as a string and the type" do
      assert_equal "orders_app", group.name
      assert_equal :consumer, group.type
    end

    it "starts with no details, no conflicts and no bootstrap servers" do
      assert_empty group.details
      assert_empty group.conflicts
      assert_nil group.bootstrap_servers
    end
  end

  describe "#declare" do
    context "when declared with the same type" do
      before { group.declare(:consumer) }

      it { assert_empty group.conflicts }
    end

    context "when declared with another type" do
      before { group.declare(:share) }

      it "records a type conflict and keeps the first type" do
        assert_equal [:type], group.conflicts
        assert_equal :consumer, group.type
      end
    end
  end

  describe "#config" do
    it "merges entries with symbol keys" do
      group.config("consumer.session.timeout.ms" => 60_000)
      group.config("consumer.heartbeat.interval.ms": 6_000)

      assert_equal(
        { "consumer.session.timeout.ms": 60_000, "consumer.heartbeat.interval.ms": 6_000 },
        group.details
      )
      assert_empty group.conflicts
    end

    context "when a config is declared again with the same value" do
      before do
        group.config("consumer.session.timeout.ms" => 60_000)
        group.config("consumer.session.timeout.ms" => "60000")
      end

      it { assert_empty group.conflicts }
    end

    context "when a config is declared again with another value" do
      before do
        group.config("consumer.session.timeout.ms" => 60_000)
        group.config("consumer.session.timeout.ms" => 50_000)
      end

      it "records the conflict and keeps the first value" do
        assert_equal [:"consumer.session.timeout.ms"], group.conflicts
        assert_equal({ "consumer.session.timeout.ms": 60_000 }, group.details)
      end
    end
  end

  describe "#to_h" do
    before { group.config("consumer.session.timeout.ms" => 60_000) }

    it "returns the declaration data" do
      assert_equal(
        {
          name: "orders_app",
          type: :consumer,
          details: { "consumer.session.timeout.ms": 60_000 },
          conflicts: []
        },
        group.to_h
      )
    end
  end
end
