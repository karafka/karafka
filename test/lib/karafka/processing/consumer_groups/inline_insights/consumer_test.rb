# frozen_string_literal: true

describe_current do
  let(:consumer) { Class.new { include Karafka::Processing::ConsumerGroups::InlineInsights::Consumer }.new }
  let(:topic) { build(:routing_topic) }
  let(:partition) { 5 }
  let(:tracker) { Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.instance }
  let(:insight_data) { { "key" => "value" } }

  before do
    consumer.stubs(
      topic: topic,
      partition: partition
    )
  end

  describe "#insights" do
    let(:insights) { consumer.insights }

    context "when insights exist" do
      before do
        tracker.stubs(:find).with(topic, partition).returns(insight_data)
      end

      it "returns the insights data" do
        assert_equal insight_data, insights
      end
    end

    context "when insights do not exist" do
      before do
        tracker.stubs(:find).with(topic, partition).returns({})
      end

      it "returns an empty hash" do
        assert_equal({}, insights)
      end
    end

    context "when we have insights and they were updated" do
      let(:new_insight_data) { { rand => rand } }

      before do
        tracker
          .stubs(:find)
          .with(topic, partition)
          .returns(insight_data, new_insight_data)
      end

      it "expect to refresh them and return new" do
        assert_equal insight_data, consumer.insights
        assert_equal new_insight_data, consumer.insights
      end
    end

    context "when we had no insights but came" do
      let(:insight_data) { {} }
      let(:new_insight_data) { { rand => rand } }

      before do
        tracker
          .stubs(:find)
          .with(topic, partition)
          .returns(insight_data, new_insight_data)
      end

      it "expect to refresh them and return new" do
        assert_equal insight_data, consumer.insights
        assert_equal new_insight_data, consumer.insights
      end
    end

    context "when we have insights and they were lost" do
      let(:new_insight_data) { {} }

      before do
        tracker
          .stubs(:find)
          .with(topic, partition)
          .returns(insight_data, new_insight_data)
      end

      it "expect not to replace with empty" do
        assert_equal insight_data, consumer.insights
        assert_equal insight_data, consumer.insights
      end
    end
  end

  describe "#insights?" do
    context "when insights exist" do
      before do
        tracker.stubs(:find).with(topic, partition).returns(insight_data)
      end

      it { assert consumer.insights? }
    end

    context "when insights do not exist" do
      it { refute consumer.insights? }
    end
  end

  describe "#statistics" do
    it "is an alias for #insights" do
      assert_equal consumer.method(:insights), consumer.method(:statistics)
    end
  end

  describe "#statistics?" do
    it "is an alias for #insights?" do
      assert_equal consumer.method(:insights?), consumer.method(:statistics?)
    end
  end
end
