# frozen_string_literal: true

# Karafka should emit `consumer.before_schedule_eofed` before each `consumer.eofed`, both with the
# consumer instance of the same partition as the caller

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
end

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

%w[consumer.before_schedule_eofed consumer.eofed].each do |event_id|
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
    eofed true
  end
end

start_karafka_and_wait_until do
  eofed = DT[:events].select { |event| event.first == "consumer.eofed" }
  eofed.map { |(_, caller)| caller.partition }.uniq.size >= 2
end

callers = DT[:events].group_by(&:last)

assert_equal 2, callers.size
assert_equal [0, 1], callers.keys.map(&:partition).sort

callers.each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal DT.topic, caller.topic.name

  ids = events.map(&:first)

  assert ids.size >= 2
  assert_equal %w[consumer.before_schedule_eofed consumer.eofed] * (ids.size / 2), ids
end
