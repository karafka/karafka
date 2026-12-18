# frozen_string_literal: true

describe_current do
  let(:expansions) { described_class.new.find(topic) }
  let(:topic) { build(:routing_topic) }

  context "when inline insights are disabled" do
    it { assert_equal [], expansions }
  end

  context "when inline insights are enabled" do
    before { topic.inline_insights(true) }

    it { assert_equal [Karafka::Processing::ConsumerGroups::InlineInsights::Consumer], expansions }
  end
end
