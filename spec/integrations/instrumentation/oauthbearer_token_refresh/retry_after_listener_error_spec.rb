# frozen_string_literal: true

# When the OAUTHBEARER token listener raises, Karafka reports the failure to librdkafka, so it
# requests a new token about 10 seconds later instead of never asking again. The error is still
# published as callbacks.oauthbearer_token_refresh.error and librdkafka reports the failure as a
# librdkafka.error authentication error.
#
# The test broker has no SASL listener. Without a token the client never connects to it, so the
# token refresh errors are the only ones.

class Listener
  def on_oauthbearer_token_refresh(_event)
    DT[:requests] << Time.now
    raise StandardError, "token endpoint down" if DT[:requests].size == 1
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

# The topic is not created: the admin client would carry the SASL config too and would wait for
# a token that never arrives. The consumer never connects either, so it does not need the topic.
draw_routes(Consumer, create_topics: false)

deadline = Time.now + 60

start_karafka_and_wait_until { DT[:requests].size >= 2 || Time.now > deadline }

assert_equal 2, DT[:requests].size

refresh_errors = DT[:errors].select { |error| error.first == "callbacks.oauthbearer_token_refresh.error" }
assert_equal 1, refresh_errors.size
assert_equal "token endpoint down", refresh_errors.first.last

auth_errors = DT[:errors].select { |error| error.first == "librdkafka.error" }
assert_equal 1, auth_errors.size
assert(auth_errors.first.last.include?("Failed to acquire SASL OAUTHBEARER token: token endpoint down"))
