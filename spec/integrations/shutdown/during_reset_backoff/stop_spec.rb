# frozen_string_literal: true

# A fetch loop error makes the listener reset its client and back off for `reset_backoff`
# (60 seconds by default). A stop request during that backoff must end it, and the listener must
# shut down without building a new client and joining the consumer group again. Otherwise the
# stop outlasts `shutdown_timeout` and Karafka forces the process out with exit code 2.

setup_karafka(allow_errors: %w[connection.listener.fetch_loop.error]) do |config|
  config.shutdown_timeout = 10_000
  config.internal.connection.reset_backoff = 60_000
end

Karafka::Connection::ConsumerGroups::Client.prepend(
  Module.new do
    private

    def build_consumer
      DT[:rebuilt] = true if DT.key?(:raised)

      super
    end
  end
)

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] = true
  end
end

draw_routes(Consumer)

Karafka.monitor.subscribe("connection.listener.fetch_loop") do
  next unless DT.key?(:consumed)
  next if DT.key?(:raised)

  DT[:raised] = true

  raise StandardError
end

Karafka.monitor.subscribe("client.reset") do
  DT[:reset] = true if DT.key?(:raised)
end

produce(DT.topic, "1")

started_at = nil

start_karafka_and_wait_until do
  next false unless DT.key?(:reset)

  started_at ||= Time.now.to_f

  Time.now.to_f - started_at >= 2
end

assert DT.key?(:reset)
assert !DT.key?(:rebuilt)
assert Karafka::Server.listeners.all?(&:stopped?)
