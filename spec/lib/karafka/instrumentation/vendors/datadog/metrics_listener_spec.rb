# frozen_string_literal: true

require "karafka/instrumentation/vendors/datadog/metrics_listener"

RSpec.describe_current do
  subject(:listener) { described_class.new }

  describe "events mapping" do
    it { expect(NotificationsChecker.valid?(listener)).to be(true) }
  end

  describe "#on_statistics_emitted" do
    context "when a metric scope is unknown" do
      subject(:listener) do
        described_class.new do |config|
          config.rd_kafka_metrics = [described_class::RdKafkaMetric.new(:count, :invalid, "test", "test")]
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

  describe "#on_worker_processed" do
    context "when distribution_mode is invalid" do
      subject(:listener) do
        described_class.new { |config| config.distribution_mode = :invalid }
      end

      let(:event) do
        jobs_queue = instance_double(
          Karafka::Processing::ConsumerGroups::JobsQueue,
          statistics: { busy: 1 }
        )

        Karafka::Core::Monitoring::Event.new("worker.processed", { jobs_queue: jobs_queue })
      end

      it "expect to raise UnsupportedOptionError with the mode" do
        expect { listener.on_worker_processed(event) }.to raise_error(
          Karafka::Errors::UnsupportedOptionError,
          "invalid"
        )
      end
    end
  end
end
