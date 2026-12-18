# frozen_string_literal: true

# An invalid `distribution_mode` makes the listener raise Karafka's own UnsupportedOptionError
# (with the mode as the message) instead of ArgumentError. The first histogram reporting runs
# on the listener fetch loop, so the error is reported on `error.occurred` as
# `connection.listener.fetch_loop.error`.
require "karafka/instrumentation/vendors/datadog/metrics_listener"
require Karafka.gem_root.join("spec/support/vendors/datadog/statsd_dummy_client")

setup_karafka(allow_errors: %w[connection.listener.fetch_loop.error])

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
  config.distribution_mode = :invalid
end

Karafka.monitor.subscribe(listener)

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(10))

start_karafka_and_wait_until do
  DT[:errors].any? { |error| error.is_a?(Karafka::Errors::UnsupportedOptionError) }
end

mode_errors = DT[:errors].select { |error| error.is_a?(Karafka::Errors::UnsupportedOptionError) }

assert_equal [":invalid"], mode_errors.map(&:message).uniq
