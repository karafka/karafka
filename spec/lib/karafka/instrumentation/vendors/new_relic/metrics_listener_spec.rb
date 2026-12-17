# frozen_string_literal: true

require "karafka/instrumentation/vendors/new_relic/metrics_listener"

RSpec.describe_current do
  subject(:listener) { described_class.new }

  describe "events mapping" do
    it { expect(NotificationsChecker.valid?(listener)).to be(true) }
  end

  describe "#on_statistics_emitted" do
    subject(:listener) do
      described_class.new do |config|
        config.rd_kafka_metrics = [described_class::RdKafkaMetric.new(:invalid, "test", "test")]
      end
    end

    let(:event) do
      Karafka::Core::Monitoring::Event.new(
        "statistics.emitted",
        { statistics: {}, group_id: "test" }
      )
    end

    it "expect to raise UnsupportedCaseError with the scope" do
      expect { listener.on_statistics_emitted(event) }.to raise_error(
        Karafka::Errors::UnsupportedCaseError,
        "invalid"
      )
    end
  end
end
