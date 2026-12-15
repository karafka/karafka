# frozen_string_literal: true

# Karafka should emit `consumer.eof` exactly once before each `consumer.eofed`, both with the
# consumer instance as the caller

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
end

class Consumer < Karafka::BaseConsumer
  def consume
  end

  def eofed
    DT[:eofed] = true
  end
end

%w[consumer.eof consumer.eofed].each do |event_id|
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
  DT.key?(:eofed)
end

assert !DT[:events].empty?

DT[:events].group_by(&:last).each do |caller, events|
  assert caller.is_a?(Consumer)
  assert_equal %w[consumer.eof consumer.eofed], events.map(&:first)
end
