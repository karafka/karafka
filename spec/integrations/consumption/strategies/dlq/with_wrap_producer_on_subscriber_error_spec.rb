# frozen_string_literal: true

# When a `worker.process` subscriber keeps raising, the DLQ dispatch should use the producer that
# the user `#wrap` provides and the code of `#wrap` after the `yield` should run

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.max_messages = 1
end

WRAP_PRODUCER = WaterDrop::Producer.new do |config|
  config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end

  def wrap(action)
    return yield unless action == :consume

    DT[:defaults] << producer.id

    default_producer = producer
    self.producer = WRAP_PRODUCER
    yield
    self.producer = default_producer
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  job = event[:job]

  next unless job.is_a?(Karafka::Processing::ConsumerGroups::Jobs::Consume)
  next unless job.messages.first.offset.zero?

  raise "subscriber error"
end

Karafka.monitor.subscribe("dead_letter_queue.dispatched") do |event|
  DT[:producers] << event[:caller].producer.id
end

draw_routes do
  topic DT.topics[0] do
    consumer Consumer
    dead_letter_queue(topic: DT.topics[1], max_retries: 1)
  end

  topic DT.topics[1] do
    active false
  end
end

produce_many(DT.topics[0], DT.uuids(2))

started_at = Time.now

start_karafka_and_wait_until do
  DT[:consumed].include?(1) || Time.now - started_at > 30
end

WRAP_PRODUCER.close

assert_equal [1], DT[:consumed]
assert_equal [WRAP_PRODUCER.id], DT[:producers]
assert_equal [Karafka.producer.id] * 3, DT[:defaults]
assert_equal 2, fetch_next_offset(DT.topics[0])
