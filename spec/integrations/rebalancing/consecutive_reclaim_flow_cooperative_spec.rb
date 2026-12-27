# frozen_string_literal: true

# When consumer reclaims messages, it should not skip and should not have duplicated
# Marking should happen automatically
# Cooperative should not collide with this.

setup_karafka do |config|
  config.max_messages = 1_000
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
end

DT[:all] = {}
DT[:data] = {}
DT[:revoked] = []
DT[:reclaimed] = []

class Consumer < Karafka::BaseConsumer
  def initialized
    @buffer = []
  end

  def consume
    DT[:running] = true
    # Only a consume after a revoke proves Karafka got the partition back
    DT[:reclaimed] << partition if DT[:revoked].include?(partition)

    messages.each do |message|
      DT[:all][partition] ||= []
      DT[:all][partition] << message.offset

      DT[:data][partition] ||= []
      DT[:data][partition] << message.raw_payload.to_i

      raise if @buffer.include?(message.offset)

      @buffer << message.offset
    end
  end

  def revoked
    DT[:revoked] << partition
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

Thread.new do
  base = -1

  loop do
    accu = []

    100.times { accu << base += 1 }

    accu.map!(&:to_s)

    produce_many(DT.topic, accu, partition: 0)
    produce_many(DT.topic, accu, partition: 1)

    sleep(rand)
  rescue WaterDrop::Errors::ProducerClosedError, Rdkafka::ClosedProducerError
    break
  end
end

consumer = setup_rdkafka_consumer("partition.assignment.strategy": "cooperative-sticky")

other = Thread.new do
  # Start the attempts only once Karafka consumed from both partitions, so the run cannot
  # end before both lists have data
  sleep(0.1) until DT[:all].values.size >= 2 && DT[:all].values.none?(&:empty?)

  loop do
    consumer.subscribe(DT.topic)
    consumer.each { break }

    10.times { break if consumer.poll(1_000) }

    consumer.unsubscribe
    consumer.poll(1_000)

    DT[:attempts] << true

    break if DT[:attempts].size >= 4
  end
end

start_karafka_and_wait_until do
  DT[:attempts].size >= 4 && !DT[:revoked].empty? &&
    DT[:revoked].uniq.all? { |partition| DT[:reclaimed].include?(partition) }
end

other.join(10) || raise

consumer.close

# Karafka must have gotten back and consumed from every partition it lost
assert_equal(
  DT[:revoked].uniq.sort,
  DT[:reclaimed].uniq.sort,
  [DT[:revoked], DT[:reclaimed]]
)

# Both partitions must have data, otherwise the checks below prove nothing
assert_equal([0, 1], DT[:all].keys.sort, DT[:all].transform_values(&:size))

# This ensures we do not skip over offsets
DT[:all].each do |partition, offsets|
  previous = offsets.first - 1

  offsets.each do |offset|
    assert_equal(
      previous + 1,
      offset,
      [previous, offset, partition]
    )

    previous = offset
  end
end

# This ensures we do not skip over messages
DT[:data].each do |partition, counters|
  previous = counters.first - 1

  counters.each do |count|
    assert_equal(
      previous + 1,
      count,
      [previous, count, partition]
    )

    previous = count
  end
end
