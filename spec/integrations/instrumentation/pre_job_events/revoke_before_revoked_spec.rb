# frozen_string_literal: true

# Karafka should emit `consumer.revoke` exactly once before `consumer.revoked` for each consumer
# that loses its partition in a rebalance, both with the consumer instance as the caller

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] = true
  end

  def revoked
    DT[:revoked] = true
  end
end

%w[consumer.revoke consumer.revoked].each do |event_id|
  Karafka.monitor.subscribe(event_id) do |event|
    DT[:events] << [event_id, event[:caller]]
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
  end
end

2.times { |partition| produce_many(DT.topic, DT.uuids(5), partition: partition) }

other = Thread.new do
  sleep(0.1) until DT.key?(:consumed)

  consumer = setup_rdkafka_consumer
  consumer.subscribe(DT.topic)
  consumer.poll(100) until DT.key?(:end)
  consumer.close
end

start_karafka_and_wait_until do
  DT.key?(:revoked)
end

DT[:end] = true
other.join

callers = DT[:events].group_by(&:last)

assert !callers.empty?

callers.each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal %w[consumer.revoke consumer.revoked], events.map(&:first)
end
