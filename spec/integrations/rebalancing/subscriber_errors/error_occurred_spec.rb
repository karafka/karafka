# frozen_string_literal: true

# When the user `error.occurred` subscriber raises as well, the error must not leave the rebalance
# callbacks: a partition is given away and taken back without a listener restart, the error is
# logged and the reclaimed partition is consumed again.

log = StringIO.new

setup_karafka(allow_errors: true) do |config|
  config.logger = Logger.new(log)
end

EVENTS = %w[
  rebalance.partitions_assign
  rebalance.partitions_assigned
  rebalance.partitions_revoke
  rebalance.partitions_revoked
].freeze

EVENTS.each do |event_name|
  Karafka.monitor.subscribe(event_name) do
    DT[:raises] << event_name
    raise StandardError, "raising rebalance subscriber"
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:type]
  raise StandardError, "raising error subscriber"
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << partition
    DT[:reclaimed] << partition if DT[:taken].include?(partition)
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
  taken = []

  until taken.size == 1
    other.poll(100)
    taken = other.assignment.to_h.fetch(DT.topic, []).map(&:partition)
  end

  other.close
  DT[:taken] << taken.first
  produce(DT.topic, DT.uuid, partition: taken.first)
end

start_karafka_and_wait_until do
  !DT[:reclaimed].empty? || DT[:errors].include?("connection.listener.fetch_loop.error")
end

other_thread.join(10) || raise

assert_equal EVENTS.sort, DT[:raises].uniq.sort
assert_equal EVENTS.map { |event_name| "callbacks.#{event_name}.error" }.sort, DT[:errors].uniq.sort
assert !DT[:reclaimed].empty?

EVENTS.each do |event_name|
  assert log.string.include?("Could not publish the callbacks.#{event_name}.error error")
end
