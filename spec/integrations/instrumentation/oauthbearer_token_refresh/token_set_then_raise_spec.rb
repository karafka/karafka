# frozen_string_literal: true

# When the OAUTHBEARER token listener sets a token and then raises, Karafka reports the failure
# too: librdkafka keeps the set token but schedules a new refresh in about 10 seconds and
# reports an authentication error, so requests keep coming about every 10 seconds while the
# listener keeps raising, instead of only after 80% of the token lifetime.
#
# The test broker has no SASL listener, so with a token set the connection attempts fail; only
# the refresh requests and the token refresh errors are asserted.

class Listener
  def on_oauthbearer_token_refresh(event)
    DT[:requests] << Time.now
    event[:bearer].oauthbearer_set_token(
      token: "fake-token",
      lifetime_ms: (Time.now.to_f * 1000).to_i + 3_600_000,
      principal_name: "test"
    )
    raise StandardError, "boom after setting the token"
  end
end

setup_karafka(
  allow_errors: %w[callbacks.oauthbearer_token_refresh.error librdkafka.error]
) do |config|
  config.kafka[:"security.protocol"] = "sasl_plaintext"
  config.kafka[:"sasl.mechanisms"] = "OAUTHBEARER"
  config.oauth.token_provider_listener = Listener.new
end

Karafka::App.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << [event[:type], event[:error].to_s]
end

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

# The topic is not created: the consumer never joins a group, because the SASL handshake with
# the test broker always fails.
draw_routes(Consumer, create_topics: false)

auth_errors = lambda do
  DT[:errors].count do |error|
    error.first == "librdkafka.error" &&
      error.last.include?("Failed to acquire SASL OAUTHBEARER token")
  end
end

deadline = Time.now + 45

start_karafka_and_wait_until { (DT[:requests].size >= 3 && auth_errors.call >= 3) || Time.now > deadline }

assert(DT[:requests].size >= 3)

refresh_errors = DT[:errors].count { |error| error.first == "callbacks.oauthbearer_token_refresh.error" }
assert(refresh_errors >= 3)

assert(auth_errors.call >= 3)
