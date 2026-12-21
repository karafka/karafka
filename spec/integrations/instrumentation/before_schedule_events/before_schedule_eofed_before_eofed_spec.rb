# frozen_string_literal: true

# Karafka should emit `consumer.before_schedule_eofed` before each `consumer.eofed`, both with the
# consumer instance as the caller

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

draw_routes do
  topic DT.topic do
    consumer Consumer
    eofed true
  end
end

start_karafka_and_wait_until do
  DT[:events].any? { |id, _| id == "consumer.eofed" }
end

assert !DT[:events].empty?

callers = DT[:events].group_by(&:last)

assert_equal 1, callers.size

callers.each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal DT.topic, caller.topic.name
  assert_equal 0, caller.partition

  ids = events.map(&:first)

  assert ids.size >= 2
  assert_equal %w[consumer.before_schedule_eofed consumer.eofed] * (ids.size / 2), ids
end
