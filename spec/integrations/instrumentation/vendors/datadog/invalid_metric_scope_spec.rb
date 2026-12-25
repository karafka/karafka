# frozen_string_literal: true

# A metric configured with an unknown scope makes the listener raise Karafka's own
# UnsupportedCaseError (with the scope as the message) instead of ArgumentError. The error is
# reported on `error.occurred` as `callbacks.statistics.error`.
require "karafka/instrumentation/vendors/datadog/metrics_listener"
require Karafka.gem_root.join("spec/support/vendors/datadog/statsd_dummy_client")

setup_karafka(allow_errors: %w[callbacks.statistics.error])

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[message.metadata.partition] << message.raw_payload
    end
  end
end

Karafka.monitor.subscribe("error.occurred") { |event| DT[:errors] << event[:error] }

listener = Karafka::Instrumentation::Vendors::Datadog::MetricsListener.new do |config|
  config.client = Vendors::Datadog::StatsdDummyClient.new
  config.rd_kafka_metrics = [
    Karafka::Instrumentation::Vendors::Datadog::MetricsListener::RdKafkaMetric.new(
      :count,
      :invalid,
      "test.metric",
      "rxmsgs"
    )
  ]
end

Karafka.monitor.subscribe(listener)

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(10))

start_karafka_and_wait_until do
  DT[:errors].any? && DT[0].size >= 10
end

scope_errors = DT[:errors].select { |error| error.is_a?(Karafka::Errors::UnsupportedCaseError) }

assert_equal [":invalid"], scope_errors.map(&:message).uniq
