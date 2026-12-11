# frozen_string_literal: true

# With `fetched_partitions_only` on, the emitted statistics must not carry the `_d` / `_fd`
# keys of the topic-level `-1` partition while the fetched partitions keep their decoration.

setup_karafka do |config|
  config.internal.statistics.consumer_groups.fetched_partitions_only = true
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Class.new(Karafka::BaseConsumer)
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event.payload[:statistics].dig("topics", DT.topic, "partitions")
  DT[:emits] << partitions if partitions
end

start_karafka_and_wait_until do
  DT[:emits].size >= 2
end

partitions = DT[:emits].last

assert partitions.key?("-1")
assert partitions["-1"].keys.none? { |key| key.end_with?("_d") }
assert partitions["0"].keys.any? { |key| key.end_with?("_d") }
assert partitions["1"].keys.any? { |key| key.end_with?("_d") }
