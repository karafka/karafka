# frozen_string_literal: true

# A user subscriber registered in the setup block that raises on `rebalance.partitions_revoked`
# must not make `Karafka::App.assignments` keep a partition that another process took over.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoked.error]) do |config|
  config.monitor.subscribe("rebalance.partitions_revoked") do
    DT[:raises] << true
    raise StandardError, "raising revoked subscriber"
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << partition
  end
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Consumer
  end
end

2.times { |partition| produce(DT.topic, DT.uuid, partition: partition) }

other = setup_rdkafka_consumer

other_thread = Thread.new do
  sleep(0.1) until DT[:consumed].uniq.size >= 2

  other.subscribe(DT.topic)

  until DT.key?(:done)
    other.poll(100)

    taken = other.assignment.to_h.fetch(DT.topic, []).map(&:partition)

    next unless taken.size == 1 && !DT.key?(:taken)

    DT[:taken] = taken
  end
end

start_karafka_and_wait_until do
  next false unless DT.key?(:taken)

  # The other member learns about its partition only after this process gave it up, but this
  # process may still wait for its new assignment
  sleep(5)

  DT[:assignments] = Karafka::App.assignments.values.flatten
  DT[:done] = true
end

other_thread.join(10) || raise
other.close

assert !DT[:raises].empty?
assert_equal([0, 1] - DT[:taken], DT[:assignments])
