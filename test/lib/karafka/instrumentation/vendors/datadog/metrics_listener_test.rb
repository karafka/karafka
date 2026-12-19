# frozen_string_literal: true

require "karafka/instrumentation/vendors/datadog/metrics_listener"

describe_current do
  let(:listener) { described_class.new }

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(listener) }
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

  describe "#on_worker_processed" do
    context "when distribution_mode is invalid" do
      let(:mode) { :invalid }

      let(:event) do
        jobs_queue = stub(statistics: { busy: 1 })
          .responds_like_instance_of(Karafka::Processing::ConsumerGroups::JobsQueue)

        Karafka::Core::Monitoring::Event.new("worker.processed", { jobs_queue: jobs_queue })
      end

      let(:listener) do
        described_class.new { |config| config.distribution_mode = mode }
      end

      it "expect to raise UnsupportedOptionError with the mode" do
        error = assert_raises(Karafka::Errors::UnsupportedOptionError) do
          listener.on_worker_processed(event)
        end

        assert_equal ":invalid", error.message
      end

      context "when distribution_mode is nil" do
        let(:mode) { nil }

        it "expect to raise UnsupportedOptionError with nil" do
          error = assert_raises(Karafka::Errors::UnsupportedOptionError) do
            listener.on_worker_processed(event)
          end

          assert_equal "nil", error.message
        end
      end

      context "when distribution_mode is a String" do
        let(:mode) { "distribution" }

        it "expect to raise UnsupportedOptionError with the quoted mode" do
          error = assert_raises(Karafka::Errors::UnsupportedOptionError) do
            listener.on_worker_processed(event)
          end

          assert_equal '"distribution"', error.message
        end
      end
    end
  end
end
