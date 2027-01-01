# frozen_string_literal: true

# An eager member that has not handled a revocation yet still has its partitions assigned in
# librdkafka, but it cannot join the next generation before it gives them up. Its sync marking
# rejected with `illegal_generation` should return `false` without another commit. With static
# membership another commit ends with a fatal `fenced_instance_id` error

setup_karafka(allow_errors: true) do |config|
  config.max_messages = 500
  config.kafka[:"group.instance.id"] = SecureRandom.uuid
  config.kafka[:"session.timeout.ms"] = 6_000
  config.kafka[:"max.poll.interval.ms"] = 6_000
end

module CommitsTracker
  def commit(*)
    super
  rescue Rdkafka::RdkafkaError => e
    DT[:codes] << e.code unless e.code == :no_offset

    raise
  end
end

Rdkafka::Consumer.prepend(CommitsTracker)

class Consumer < Karafka::BaseConsumer
  def consume
    return if DT.key?(:results)

    # Runs longer than `max.poll.interval.ms`, so the group rebalances without waiting for us
    messages.each do |message|
      sleep(0.05)

      DT[:started] << true

      next if mark_as_consumed!(message)

      DT[:results] << false

      return
    end
  # The broker may fence us before the first rejected commit
  rescue Rdkafka::RdkafkaError => e
    DT[:results] << e.code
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

2.times do |partition|
  produce_many(DT.topic, DT.uuids(500), partition: partition)
end

other = Thread.new do
  sleep(0.1) until DT.key?(:started)

  consumer = setup_rdkafka_consumer(
    "group.instance.id": SecureRandom.uuid,
    "session.timeout.ms": 6_000,
    "max.poll.interval.ms": 6_000
  )
  consumer.subscribe(DT.topic)
  consumer.poll(100) until DT.key?(:results)
  consumer.close
end

start_karafka_and_wait_until do
  DT.key?(:results)
end

other.join

if DT[:codes].first == :illegal_generation
  assert_equal false, DT[:results].first
  assert !DT[:codes].include?(:fenced_instance_id)
else
  assert_equal :fenced_instance_id, DT[:codes].first
end
