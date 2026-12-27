# frozen_string_literal: true

require "karafka/instrumentation/vendors/new_relic/metrics_listener"

describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end

  describe "#on_statistics_emitted" do
    let(:scope) { :invalid }

    let(:event) do
      Karafka::Core::Monitoring::Event.new(
        "statistics.emitted",
        { statistics: {}, group_id: "test" }
      )
    end

    let(:listener) do
      described_class.new do |config|
        config.rd_kafka_metrics = [described_class::RdKafkaMetric.new(scope, "test", "test")]
      end
    end

    it "expect to raise UnsupportedCaseError with the scope" do
      error = assert_raises(Karafka::Errors::UnsupportedCaseError) do
        listener.on_statistics_emitted(event)
      end

      assert_equal ":invalid", error.message
    end

    context "when the scope is a String" do
      let(:scope) { "root" }

      it "expect to raise UnsupportedCaseError with the quoted scope" do
        error = assert_raises(Karafka::Errors::UnsupportedCaseError) do
          listener.on_statistics_emitted(event)
        end

        assert_equal '"root"', error.message
      end
    end
  end
end
