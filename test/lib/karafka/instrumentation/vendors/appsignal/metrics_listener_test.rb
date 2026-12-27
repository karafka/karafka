# frozen_string_literal: true

require "karafka/instrumentation/vendors/appsignal/metrics_listener"

describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
  end

  describe "USER_CONSUMER_ERROR_TYPES coverage" do
    it "includes all consumer error types defined in the source code" do
      coverage = ErrorTypesChecker.check_consumer_error_types_coverage(described_class)
      missing = coverage[:missing].join(", ")

      assert_empty coverage[:missing],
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

    let(:listener) do
      described_class.new do |config|
        config.rd_kafka_metrics = [described_class::RdKafkaMetric.new(:count, scope, "test", "test")]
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
