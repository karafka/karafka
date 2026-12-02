# frozen_string_literal: true

# With max_wait_time of 100 ms or less, a retryable poll error such as max_poll_exceeded should
# still be retried, as it is with a longer max_wait_time. It should not be raised, as then the
# listener reports a fetch_loop error and resets the client.

setup_karafka(allow_errors: true) do |config|
  config.max_wait_time = 100
  config.kafka[:"session.timeout.ms"] = 6_000
  config.kafka[:"max.poll.interval.ms"] = 7_000
end

Karafka.monitor.subscribe("error.occurred") do |event|
  code = event[:error].respond_to?(:code) ? event[:error].code : event[:error].class.name
  DT[:errors] << [event[:type], code]
end

class Consumer < Karafka::BaseConsumer
  def consume
    # Blocks the listener past max.poll.interval.ms once, so the next poll returns
    # max_poll_exceeded
    unless DT.key?(:slept)
      DT[:slept] << Time.now
      sleep(10)
    end

    DT[:consumed] << messages.size
  end
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(10))

start_karafka_and_wait_until do
  produce_many(DT.topic, DT.uuids(1)) if DT.key?(:slept)
  sleep(0.5)
  DT.key?(:slept) && Time.now - DT[:slept].first > 30
end

max_poll = DT[:errors].select { |error| error.last == :max_poll_exceeded }
raised = DT[:errors].select { |error| error.first == "connection.listener.fetch_loop.error" }

assert !max_poll.empty?, "max_poll_exceeded did not happen"
assert_equal [], raised, "max_poll_exceeded was raised instead of retried"
