# frozen_string_literal: true

# A paused partition is resumed only at the start of a listener loop iteration, so a retry never
# runs before the pause expires: every gap between retries is at least `pause.timeout`. How much
# later depends on the loop. With `max_wait_time` (1s) above the backoff (800ms), the poll that
# runs while the partition is paused usually uses the full `max_wait_time` and the retry lands
# about 2s after the previous consume, so the backoff itself is not honored. It can be sooner:
# when the error handling of the failed job takes longer than the backoff, the pause is already
# expired on the next loop and the retry comes after a single poll. The backoff is above the
# default `fetch.wait.max.ms` (0.5s), below which refetching would mask the pause. The pause
# instrumentation always reports the configured backoff, not the real delay.

setup_karafka(allow_errors: true) do |config|
  config.max_wait_time = 1_000
  config.max_messages = 1
  config.pause.with_exponential_backoff = false
  config.pause.timeout = 800
  config.pause.max_timeout = 800
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed_at] << Time.now.to_f

    raise StandardError
  end
end

Karafka::App.monitor.subscribe("consumer.consuming.pause") do |event|
  next if event[:manual]

  DT[:timeouts] << event[:timeout]
end

draw_routes(Consumer)

produce(DT.topic, "0")

start_karafka_and_wait_until do
  DT[:consumed_at].size >= 5
end

assert(DT[:timeouts].size >= DT[:consumed_at].size - 1, DT[:timeouts])
assert(DT[:timeouts].all?(800), DT[:timeouts])

DT[:consumed_at].each_cons(2) do |previous, current|
  assert(
    current - previous >= 0.8 - 0.05,
    "Expected #{current - previous} to be at least the 800ms pause before the retry"
  )
end
