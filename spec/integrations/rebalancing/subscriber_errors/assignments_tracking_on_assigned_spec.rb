# frozen_string_literal: true

# A user subscriber registered in the setup block that raises on `rebalance.partitions_assigned`
# must not make `Karafka::App.assignments` miss the partitions this process consumes.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_assigned.error]) do |config|
  config.monitor.subscribe("rebalance.partitions_assigned") do
    DT[:raises] << true
    raise StandardError, "raising assigned subscriber"
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:assignments][partition] = Karafka::App.assignments[topic]
  end
end

DT[:assignments] = {}

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }

start_karafka_and_wait_until do
  DT[:assignments].size >= 2
end

assert !DT[:raises].empty?
assert_equal([0, 1], DT[:assignments][0])
assert_equal([0, 1], DT[:assignments][1])
