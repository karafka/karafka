# frozen_string_literal: true

# The OSS consumer group statistics decorator decorates every partition of the subscribed topics,
# including the ones this consumer does not fetch: the topic-level `-1` partition and the
# partition owned by another member of the consumer group. A second raw client joins the same
# group and takes one of the two partitions, so the Karafka consumer sees one partition fetched
# and one not.

setup_karafka

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Class.new(Karafka::BaseConsumer)
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event.payload[:statistics].dig("topics", DT.topic, "partitions")
  next unless partitions

  states = partitions.except("-1").values.map { |partition| partition["fetch_state"] }

  if states.count("active") == 1 && states.count { |state| state != "active" } == 1
    DT[:split] << partitions
  end
end

extra = Rdkafka::Config.new(
  "bootstrap.servers": Karafka::App.config.kafka[:"bootstrap.servers"],
  "group.id": Karafka::App.routes.first.id,
  "auto.offset.reset": "earliest"
).consumer

extra.subscribe(DT.topic)

DT[:stop_extra] = false

extra_thread = Thread.new do
  until DT[:stop_extra]
    extra.poll(200)
  end
end

start_karafka_and_wait_until do
  DT[:split].size >= 2
end

DT[:stop_extra] = true
extra_thread.join
extra.close

partitions = DT[:split].last
active = partitions.except("-1").values.select { |state| state["fetch_state"] == "active" }
unassigned = partitions.except("-1").values.reject { |state| state["fetch_state"] == "active" }

assert_equal 1, active.size
assert_equal 1, unassigned.size
assert active.first.keys.any? { |key| key.end_with?("_d") }
assert unassigned.first.keys.any? { |key| key.end_with?("_d") }
assert partitions["-1"].keys.any? { |key| key.end_with?("_d") }
