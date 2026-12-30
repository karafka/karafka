# frozen_string_literal: true

# When the OAUTHBEARER token listener is running while the client closes and then raises, the
# callback must not report the failure to that closing client: on karafka-rdkafka 0.32.3 close
# holds the lock the report needs while it waits for the callback thread, so reporting would
# hang the shutdown forever. A closing client needs no new token anyway. The refresh error is
# still published and close finishes as soon as the listener returns.
#
# The test broker has no SASL listener. The first listener call sets a short-lived token, so
# librdkafka asks for a new one while the admin block is still open.

class Listener
  def on_oauthbearer_token_refresh(event)
    DT[:requests] << Time.now

    if DT[:requests].size == 1
      event[:bearer].oauthbearer_set_token(
        token: "fake-token",
        lifetime_ms: (Time.now.to_f * 1000).to_i + 4_000,
        principal_name: "test"
      )
      return
    end

    DT[:inside] = true
    sleep(3)
    raise StandardError, "token endpoint down"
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

deadline = Time.now + 60

Karafka::Admin.with_admin do |_admin|
  sleep(0.01) until DT.key?(:inside) || Time.now > deadline
  # The block ends while the listener is still running, so close waits for its thread
  DT[:block_end] = Time.now
end

close_time = Time.now

assert_equal 2, DT[:requests].size

# The listener sleeps 3 seconds; without the guard close never finishes on karafka-rdkafka
# 0.32.3, because the callback blocks on the lock close holds. Give it a generous margin for
# slow machines.
assert(close_time - DT[:block_end] < 10, "admin close took #{close_time - DT[:block_end]}s")

refresh_errors = DT[:errors].select { |error| error.first == "callbacks.oauthbearer_token_refresh.error" }
assert_equal 1, refresh_errors.size
assert_equal "token endpoint down", refresh_errors.first.last

# The failure is not reported to the closing client, so no second error comes
report_errors = DT[:errors].select { |error| error.first == "callbacks.oauthbearer_set_token_failure.error" }
assert_equal 0, report_errors.size
