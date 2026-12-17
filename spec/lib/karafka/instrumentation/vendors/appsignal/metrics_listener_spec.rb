# frozen_string_literal: true

require "karafka/instrumentation/vendors/appsignal/metrics_listener"

RSpec.describe_current do
  subject(:listener) { described_class.new }

  describe "events mapping" do
    it { expect(NotificationsChecker.valid?(listener)).to be(true) }
  end

  describe "USER_CONSUMER_ERROR_TYPES coverage" do
    it "includes all consumer error types defined in the source code" do
      coverage = ErrorTypesChecker.check_consumer_error_types_coverage(described_class)
      missing = coverage[:missing].join(", ")

      expect(coverage[:missing]).to be_empty,
        "Appsignal metrics listener USER_CONSUMER_ERROR_TYPES is missing: #{missing}"
    end
  end

  describe "#on_statistics_emitted" do
    let(:scope) { :invalid }

    let(:event) do
      Karafka::Core::Monitoring::Event.new(
        "statistics.emitted",
        { statistics: {}, group_id: "test" }
      )
    end

    subject(:listener) do
      described_class.new do |config|
        config.rd_kafka_metrics = [described_class::RdKafkaMetric.new(:count, scope, "test", "test")]
      end
    end

    it "expect to raise UnsupportedCaseError with the scope" do
      expect { listener.on_statistics_emitted(event) }.to raise_error(
        Karafka::Errors::UnsupportedCaseError,
        ":invalid"
      )
    end

    context "when the scope is a String" do
      let(:scope) { "root" }

      it "expect to raise UnsupportedCaseError with the quoted scope" do
        expect { listener.on_statistics_emitted(event) }.to raise_error(
          Karafka::Errors::UnsupportedCaseError,
          '"root"'
        )
      end
    end
  end
end
