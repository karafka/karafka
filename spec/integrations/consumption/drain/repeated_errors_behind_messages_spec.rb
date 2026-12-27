# frozen_string_literal: true

# When librdkafka queued many errors behind a message, the drain takes all of them in one call. It
# should report each of them, but neither wait nor reset the client, even when there are more of
# them than a blocking poll would retry, and consume the messages that follow them with no gap.

MESSAGES = 200
# More than `MAX_POLL_RETRIES` of the client
ERRORS = 25
TOPIC_AUTHORIZATION_FAILED = 29

setup_karafka(allow_errors: %w[connection.client.poll.error]) do |config|
  config.max_messages = 50
  config.kafka[:"max.partition.fetch.bytes"] = 1_024
end

module InjectedErrors
  def poll_batch_nb(...)
    return super if DT.key?(:injected)

    DT[:injected] = true

    errors = Array.new(ERRORS) do
      Rdkafka::RdkafkaError.new(TOPIC_AUTHORIZATION_FAILED)
    end

    [*errors, *super]
  end
end

Rdkafka::Consumer.prepend(InjectedErrors)

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << [event[:error].code, Process.clock_gettime(Process::CLOCK_MONOTONIC)]
end

Karafka.monitor.subscribe("client.reset") do
  DT[:resets] << true
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:offsets].concat(messages.map(&:offset))
  end
end

draw_routes(Consumer)
produce_many(DT.topic, DT.uuids(MESSAGES))

start_karafka_and_wait_until do
  DT[:offsets].size >= MESSAGES
end

assert_equal [:topic_authorization_failed] * ERRORS, DT[:errors].map(&:first)
# A backoff per error would take over 30 seconds
assert (DT[:errors].last.last - DT[:errors].first.last) < 5
assert DT[:resets].empty?
assert_equal (0...MESSAGES).to_a, DT[:offsets]
