# frozen_string_literal: true

# Karafka should emit `consumer.shutting_down` exactly once before `consumer.shutdown` for each
# consumer when the process stops, both with the consumer instance as the caller

setup_karafka

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:partitions] << messages.metadata.partition
  end
end

%w[consumer.shutting_down consumer.shutdown].each do |event_id|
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

start_karafka_and_wait_until do
  DT[:partitions].uniq.size >= 2
end

callers = DT[:events].group_by(&:last)

assert_equal 2, callers.size

callers.each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal %w[consumer.shutting_down consumer.shutdown], events.map(&:first)
end
