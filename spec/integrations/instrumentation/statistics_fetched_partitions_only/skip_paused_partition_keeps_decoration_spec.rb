# frozen_string_literal: true

# With `fetched_partitions_only` on, a paused partition must keep its decoration. The consumer
# owns both partitions of the topic, pauses one of them for a long time and keeps fetching the
# other. The listener only resumes expired pauses, so no `client.resume` may happen for the
# paused partition during the run and every statistics emission after the pause must still
# decorate it.

setup_karafka do |config|
  config.internal.statistics.consumer_groups.fetched_partitions_only = true
  config.kafka[:"statistics.interval.ms"] = 500
end

class Consumer < Karafka::BaseConsumer
  def consume
    return unless DT[:paused].empty?

    pause(:consecutive, 1_000_000)
    DT[:paused] << true
  end
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

Karafka::App.monitor.subscribe("client.resume") do |event|
  next unless event.payload[:topic] == DT.topic && event.payload[:partition] == 1

  DT[:resumes] << true
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event.payload[:statistics].dig("topics", DT.topic, "partitions")
  next unless partitions
  next if DT[:paused].empty?

  DT[:after_pause] << [partitions, DT[:resumes].size]
end

produce(DT.topic, "start", { partition: 1 })

start_karafka_and_wait_until do
  DT[:after_pause].size >= 3
end

DT[:after_pause].each do |partitions, resumes_before|
  assert_equal 0, resumes_before
  assert partitions["1"]["fetch_state"] == "active"
  assert partitions["1"].keys.any? { |key| key.end_with?("_d") }
end

assert_equal 0, DT[:resumes].size
assert DT[:after_pause].last.first["0"].keys.any? { |key| key.end_with?("_d") }
