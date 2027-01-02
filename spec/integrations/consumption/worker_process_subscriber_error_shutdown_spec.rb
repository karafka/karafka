# frozen_string_literal: true

# When Karafka stops while a batch waits for the retry after a `worker.process` subscriber error, the
# offset should not move past this batch

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
  config.pause.timeout = 60_000
  config.pause.max_timeout = 60_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  job = event[:job]

  next unless job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Consume)
  next unless job.messages.first.offset == 1

  DT[:failed] << Time.now

  raise "subscriber error"
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(4))

start_karafka_and_wait_until do
  # Gives the next messages time to be consumed if the partition is not paused
  DT[:failed].any? && Time.now - DT[:failed].first > 3
end

assert_equal 1, DT[:failed].size
assert_equal [0], DT[:consumed]
assert_equal 1, fetch_next_offset
