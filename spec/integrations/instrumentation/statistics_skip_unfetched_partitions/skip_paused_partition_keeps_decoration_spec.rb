# frozen_string_literal: true

# With `skip_unfetched_partitions` on, a paused partition must keep its decoration: pausing only
# sets a flag on the librdkafka toppar and never changes its `fetch_state`, so the partition keeps
# reporting `active` (see `rd_kafka_toppar_pause_resume` in librdkafka). The consumer pauses the
# partition it owns as soon as it gets a message on it, while the other partition keeps being
# fetched. Every statistics emission after the pause carries a paused-but-active partition and
# must keep decorating it.

setup_karafka do |config|
  config.internal.statistics.consumer_groups.skip_unfetched_partitions = true
  config.kafka[:"statistics.interval.ms"] = 500
end

class Consumer < Karafka::BaseConsumer
  def consume
    return unless DT[:paused].empty?

    # Pause the partition we own. It keeps reporting `fetch_state` `active`.
    pause(0, -1)
    DT[:paused] << true
  end
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event.payload[:statistics].dig("topics", DT.topic, "partitions")
  next unless partitions

  DT[:after_pause] << partitions unless DT[:paused].empty?
end

# Trigger the first consumption so the consumer pauses partition 1
produce(DT.topic, "start", { partition: 1 })

start_karafka_and_wait_until do
  DT[:after_pause].size >= 3
end

DT[:after_pause].each do |partitions|
  assert partitions["1"]["fetch_state"] == "active"
  assert partitions["1"].keys.any? { |key| key.end_with?("_d") }
end

assert DT[:after_pause].last["0"].keys.any? { |key| key.end_with?("_d") }
