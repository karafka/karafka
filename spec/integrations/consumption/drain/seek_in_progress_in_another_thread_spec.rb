# frozen_string_literal: true

# A seek to a time asks the brokers for the offset and holds the client lock meanwhile, which can
# take many seconds when they are slow. A batch should not wait for it before it drains: the other
# partitions should be consumed all that time and the seek should still win once it is done.

SEEK_TIME = 5

setup_karafka(duplications_detection: false) do |config|
  config.concurrency = 2
end

module SlowOffsetsForTimes
  def offsets_for_times(...)
    DT[:seek_started] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    sleep(SEEK_TIME)
    DT[:seek_finished] = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    super
  end
end

Rdkafka::Consumer.prepend(SlowOffsetsForTimes)

track_drains

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:client] = client
    DT[partition].concat(messages.map(&:offset))
    DT[:batches] << Process.clock_gettime(Process::CLOCK_MONOTONIC) if partition.zero?
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
  end
end

produce_many(DT.topic, DT.uuids(10), partition: 1)

producer = Thread.new do
  until DT.key?(:finished)
    produce_many(DT.topic, DT.uuids(5), partition: 0)
    sleep(0.05)
  end
end

seeker = Thread.new do
  sleep(0.1) until DT[1].size >= 10 && DT[0].size >= 50

  # All the messages are newer, so it points to the first one
  DT[:client].seek(Karafka::Messages::Seek.new(DT.topic, 1, Time.now - 3_600))
end

start_karafka_and_wait_until do
  next false if seeker.alive? || DT[1].size < 20

  # Karafka closes the producer when it stops
  DT[:finished] = true
  producer.join
end

during_seek = DT[:batches].count { |at| at.between?(DT[:seek_started], DT[:seek_finished]) }

assert DT[:drains].any?(&:positive?)
# With `max_wait_time` of 200 ms there is time for over 20 batches. Waiting for the lock gives one
assert during_seek >= 5, during_seek
assert_equal (0..9).to_a * 2, DT[1]
assert_equal (0..DT[0].last).to_a, DT[0]
