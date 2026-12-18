# frozen_string_literal: true

require "karafka/instrumentation/vendors/datadog/metrics_listener"

RSpec.describe_current do
  subject(:listener) { described_class.new }

  describe "events mapping" do
    it { expect(NotificationsChecker.valid?(listener)).to be(true) }
  end

  describe "#on_statistics_emitted" do
    context "when a metric scope is unknown" do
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

  describe "#on_worker_processed" do
    context "when distribution_mode is invalid" do
      let(:mode) { :invalid }

      let(:event) do
        jobs_queue = instance_double(
          Karafka::Processing::ConsumerGroups::JobsQueue,
          statistics: { busy: 1 }
        )

        Karafka::Core::Monitoring::Event.new("worker.processed", { jobs_queue: jobs_queue })
      end

      subject(:listener) do
        described_class.new { |config| config.distribution_mode = mode }
      end

      it "expect to raise UnsupportedOptionError with the mode" do
        expect { listener.on_worker_processed(event) }.to raise_error(
          Karafka::Errors::UnsupportedOptionError,
          ":invalid"
        )
      end

      context "when distribution_mode is nil" do
        let(:mode) { nil }

        it "expect to raise UnsupportedOptionError with nil" do
          expect { listener.on_worker_processed(event) }.to raise_error(
            Karafka::Errors::UnsupportedOptionError,
            "nil"
          )
        end
      end

      context "when distribution_mode is a String" do
        let(:mode) { "distribution" }

        it "expect to raise UnsupportedOptionError with the quoted mode" do
          expect { listener.on_worker_processed(event) }.to raise_error(
            Karafka::Errors::UnsupportedOptionError,
            '"distribution"'
          )
        end
      end
    end
  end
end
