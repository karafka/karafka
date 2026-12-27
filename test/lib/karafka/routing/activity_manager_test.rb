# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new }

  describe "#include and #active?" do
    context "when trying to include something of an invalid type" do
      let(:expected_error) { Karafka::Errors::UnsupportedCaseError }

      it { assert_raises(expected_error) { manager.include("na", 1) } }
    end

    context "when nothing is included and nothing is excluded" do
      it { assert_same true, manager.active?(:subscription_groups, "test") }
    end

    context "when topic is in the included" do
      before { manager.include(:topics, "topic1") }

      it { assert_same true, manager.active?(:topics, "topic1") }
      it { assert_same false, manager.active?(:topics, "topic2") }
    end

    context "when included as a wildcard pattern" do
      before { manager.include(:topics, "app-a-*") }

      it { assert_same true, manager.active?(:topics, "app-a-topic-1") }
      it { assert_same true, manager.active?(:topics, "app-a-topic-2") }
      it { assert_same false, manager.active?(:topics, "another-app-a-topic-1") }
    end

    context "when included as a consumer group wildcard pattern" do
      before { manager.include(:consumer_groups, "app-a-*") }

      it { assert_same true, manager.active?(:consumer_groups, "app-a-group") }
      it { assert_same false, manager.active?(:consumer_groups, "app-b-group") }
    end

    context "when included as a subscription group wildcard pattern" do
      before { manager.include(:subscription_groups, "app-a-*") }

      it { assert_same true, manager.active?(:subscription_groups, "app-a-group") }
      it { assert_same false, manager.active?(:subscription_groups, "app-b-group") }
    end
  end

  describe "#exclude and #active?" do
    context "when trying to exclude something of an invalid type" do
      let(:expected_error) { Karafka::Errors::UnsupportedCaseError }

      it { assert_raises(expected_error) { manager.exclude("na", 1) } }
    end

    context "when topic is in the excluded only" do
      before { manager.exclude(:topics, "topic1") }

      it { assert_same false, manager.active?(:topics, "topic1") }
      it { assert_same true, manager.active?(:topics, "topic2") }
    end

    context "when topic is in the included and excluded at the same time" do
      before do
        manager.include(:topics, "topic1")
        manager.exclude(:topics, "topic1")
      end

      it { assert_same true, manager.active?(:topics, "topic1") }
      it { assert_same false, manager.active?(:topics, "topic2") }
    end

    context "when different topics are both included and excluded" do
      before do
        manager.include(:topics, "topic1")
        manager.exclude(:topics, "topic2")
      end

      it { assert_same true, manager.active?(:topics, "topic1") }
      it { assert_same false, manager.active?(:topics, "topic2") }
    end

    context "when excluded as a wildcard pattern" do
      before { manager.exclude(:topics, "app-a-*") }

      it { assert_same false, manager.active?(:topics, "app-a-topic-1") }
      it { assert_same false, manager.active?(:topics, "app-a-topic-2") }
      it { assert_same true, manager.active?(:topics, "another-app-a-topic-1") }
    end

    context "when excluded value is a non-string (e.g. an array passed as a single name)" do
      # Such a value can never equal a real (string) topic name and must not be treated as a
      # wildcard, otherwise `File.fnmatch?` would raise a `TypeError`. It should behave as a
      # non-matching literal, leaving the topic active.
      before { manager.exclude(:topics, ["topic1"]) }

      it { manager.active?(:topics, "topic1") }
      it { assert_same true, manager.active?(:topics, "topic1") }
      it { assert_same true, manager.active?(:topics, "topic2") }
    end
  end

  describe ".wildcard?" do
    it { assert_same false, described_class.wildcard?("topic1") }
    it { assert_same true, described_class.wildcard?("app-a-*") }
    it { assert_same true, described_class.wildcard?("app-a-topic-?") }
    it { assert_same true, described_class.wildcard?("app-a-[12]") }
    it { assert_same false, described_class.wildcard?(["topic1"]) }
    it { assert_same false, described_class.wildcard?(nil) }
    it { assert_same false, described_class.wildcard?(:"app-a-*") }
  end

  describe "#to_h" do
    before do
      manager.include(:topics, "t1")
      manager.exclude(:topics, "t2")
      manager.include(:subscription_groups, "sg1")
      manager.exclude(:subscription_groups, "sg2")
      manager.include(:consumer_groups, "cg1")
      manager.exclude(:consumer_groups, "cg2")
    end

    it { assert_equal %w[t1], manager.to_h[:include_topics] }
    it { assert_equal %w[t2], manager.to_h[:exclude_topics] }
    it { assert_equal %w[sg1], manager.to_h[:include_subscription_groups] }
    it { assert_equal %w[sg2], manager.to_h[:exclude_subscription_groups] }
    it { assert_equal %w[cg1], manager.to_h[:include_consumer_groups] }
    it { assert_equal %w[cg2], manager.to_h[:exclude_consumer_groups] }
  end

  describe "#clear" do
    before do
      manager.include(:consumer_groups, "na")
      manager.include(:subscription_groups, "na")
      manager.include(:topics, "na")

      manager.clear
    end

    it { assert_same true, manager.to_h.values.all?(&:empty?) }
  end
end
