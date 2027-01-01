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

    context "when one call has a config as a string and as a symbol with different values" do
      before do
        group.config("consumer.session.timeout.ms" => 60_000, :"consumer.session.timeout.ms" => 50_000)
      end

      it "records the conflict and keeps the first value" do
        assert_equal [:"consumer.session.timeout.ms"], group.conflicts
        assert_equal({ "consumer.session.timeout.ms": 60_000 }, group.details)
      end
    end
  end

  describe "#forget" do
    let(:source) { Object.new }

    before do
      group.config("consumer.session.timeout.ms" => 60_000)
      group.declare(:consumer, source)
      group.config("consumer.session.timeout.ms" => 60_000, "consumer.heartbeat.interval.ms" => 6_000)
    end

    it "removes only the configs of that source" do
      assert_same false, group.forget(source)
      assert_equal({ "consumer.session.timeout.ms": 60_000 }, group.details)
    end

    it "reports when no source is left" do
      group.forget(source)

      assert_same true, group.forget(described_class::DEFAULT_SOURCE)
      assert_empty group.details
    end
  end

  describe "#forget and bootstrap servers" do
    let(:source) { Object.new }

    before do
      group.config("consumer.session.timeout.ms" => 60_000)
      group.declare(:consumer, source)
      group.bootstrap_servers = "other:9092"
    end

    it "resets them when only the standalone DSL declares the group" do
      group.forget(source)

      assert_nil group.bootstrap_servers
    end

    it "keeps them while another routing source declares the group" do
      group.declare(:consumer, Object.new)
      group.forget(source)

      assert_equal "other:9092", group.bootstrap_servers
    end

    it "keeps them when only another routing source is left" do
      group.declare(:consumer, Object.new)
      group.forget(source)
      group.forget(described_class::DEFAULT_SOURCE)

      assert_equal "other:9092", group.bootstrap_servers
    end
  end

  describe "#dup" do
    before { group.config("consumer.session.timeout.ms" => 60_000) }

    it "does not share configs or conflicts with the copy" do
      copy = group.dup
      copy.config("consumer.heartbeat.interval.ms" => 6_000, "consumer.session.timeout.ms" => 1)

      assert_equal({ "consumer.session.timeout.ms": 60_000 }, group.details)
      assert_empty group.conflicts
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
