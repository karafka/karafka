# frozen_string_literal: true

# With `skip_unfetched_partitions` on, a paused partition must keep its decoration: pausing only
# sets a flag on the librdkafka toppar and never changes its `fetch_state`, so the partition keeps
# reporting `active` (see `rd_kafka_toppar_pause_resume` in librdkafka). The consumer pauses the
# partition it owns for a long time (`:consecutive` offset, no rewind), while the other partition
# keeps being fetched. The listener only resumes expired pauses, so no `client.resume` may happen
# for the paused partition during the run. Every statistics emission after the pause must still
# decorate it.

setup_karafka do |config|
  config.internal.statistics.consumer_groups.skip_unfetched_partitions = true
  config.kafka[:"statistics.interval.ms"] = 500
end

class Consumer < Karafka::BaseConsumer
  def consume
    return unless DT[:paused].empty?

    # Pause the partition we own for ~16 minutes without rewinding the consecutive offset.
    # It keeps reporting `fetch_state` `active` while paused.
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

  # Keep the emission together with the number of resumes seen so far, so we can assert that
  # no resume happened before each checked emission
  DT[:after_pause] << [partitions, DT[:resumes].size]
end

# Trigger the first consumption so the consumer pauses partition 1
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
