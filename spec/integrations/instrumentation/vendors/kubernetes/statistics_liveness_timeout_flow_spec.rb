# frozen_string_literal: true

# When a subscription group's client stops emitting statistics while its listener keeps
# looping, the liveness probe should report unhealthy with statistics_ttl_exceeded true.

require "net/http"
require "karafka/instrumentation/vendors/kubernetes/liveness_listener"

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

draw_routes(Consumer)

listener = Karafka::Instrumentation::Vendors::Kubernetes::LivenessListener.new(
  hostname: "127.0.0.1",
  port: 9028,
  statistics_ttl: 1_000
)

Karafka.monitor.subscribe(listener)
Karafka.monitor.subscribe("statistics.emitted") { DT[:stats] << true }

def probe
  response = Net::HTTP.get_response(URI.parse("http://127.0.0.1:9028/"))
  JSON.parse(response.body)
end

Thread.new do
  sleep(0.1) until Karafka::App.running?
  sleep(0.5) # Give a bit of time for the tcp server to start after the app starts running

  sleep(0.05) until DT[:stats].size >= 3

  DT[:fresh] = probe

  # Simulate a frozen librdkafka main thread: stop delivering statistics for the subscription
  # group while its listener keeps looping
  sg_id = Karafka::App.subscription_groups.values.flatten.first.id
  Karafka::Core::Instrumentation.statistics_callbacks.delete(sg_id)

  sleep(2)

  DT[:stale] = probe
  DT[:done] = true
end

start_karafka_and_wait_until do
  DT.key?(:done)
end

assert_equal "healthy", DT[:fresh]["status"]
assert_equal false, DT[:fresh]["errors"]["statistics_ttl_exceeded"]
assert_equal "unhealthy", DT[:stale]["status"]
assert_equal true, DT[:stale]["errors"]["statistics_ttl_exceeded"]
assert_equal false, DT[:stale]["errors"]["polling_ttl_exceeded"]
assert_equal false, DT[:stale]["errors"]["stability_ttl_exceeded"]
assert_equal false, DT[:stale]["errors"]["unrecoverable"]
