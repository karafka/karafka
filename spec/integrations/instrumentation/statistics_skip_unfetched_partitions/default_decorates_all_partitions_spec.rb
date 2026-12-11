# frozen_string_literal: true

# By default the consumer group statistics decorate every partition of the subscribed topics:
# the topic-level `-1` partition and all the data partitions, also the ones owned by other
# members of the consumer group.

setup_karafka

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
assert partitions["-1"].keys.any? { |key| key.end_with?("_d") }
assert partitions["0"].keys.any? { |key| key.end_with?("_d") }
assert partitions["1"].keys.any? { |key| key.end_with?("_d") }
