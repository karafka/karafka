# frozen_string_literal: true

describe_current do
  let(:listener) { described_class.new }
  let(:tracker) { Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.instance }
  let(:group_id) { rand.to_s }
  let(:statistics) { { rand => rand } }
  let(:event) { { group_id: group_id, statistics: statistics } }

  describe "#on_statistics_emitted" do
    it "expect to use tracker and give it group id and statistics" do
      tracker.expects(:add).with(group_id, statistics)

      listener.on_statistics_emitted(event)
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end
end
