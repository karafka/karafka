# frozen_string_literal: true

# When consumer looses the partition but later on gets it back, it should not have duplicates
# as long as marking always happened (which is the case in this scenario)
# There also should be no duplicates

setup_karafka do |config|
  config.max_messages = 1_000
  config.kafka[:"partition.assignment.strategy"] = "cooperative-sticky"
end

DT[:all] = { 0 => [], 1 => [] }
DT[:data] = { 0 => [], 1 => [] }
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
      DT[:all][partition] << message.offset
      DT[:data][partition] << message.raw_payload.to_i

      raise if @buffer.include?(message.offset)

      @buffer << message.offset
    end

    mark_as_consumed(messages.last)
  end

  def revoked
    DT[:revoked] << partition
  end
end

draw_topics do
  topic DT.topics[0] do
    partitions 2
  end
end

draw_routes do
  topic DT.topics[0] do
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

other = Thread.new do
  # Join only once Karafka consumed from both partitions, so our attempts cannot end the
  # run before both lists have data and its group join does not hit our first commit
  sleep(0.1) until DT[:all].values.none?(&:empty?)

  loop do
    consumer = setup_rdkafka_consumer("partition.assignment.strategy": "cooperative-sticky")
    consumer.subscribe(DT.topic)

    consumer.each do |message|
      DT[:all][message.partition] << message.offset
      DT[:data][message.partition] << message.payload.to_i

      consumer.store_offset(message)

      begin
        consumer.commit
      # Karafka joining may bump the generation, which is an ownership loss like in Karafka.
      # Auto-commit or revocation may also leave nothing stored to commit (no_offset)
      rescue Rdkafka::RdkafkaError => e
        raise unless %i[
          illegal_generation unknown_member_id assignment_lost no_offset
        ].include?(e.code)
      end

      break
    end

    consumer.close

    DT[:attempts] << true

    break if DT[:attempts].size >= 3
  end
end

start_karafka_and_wait_until do
  DT[:attempts].size >= 3 && !DT[:revoked].empty? &&
    DT[:revoked].uniq.all? { |partition| DT[:reclaimed].include?(partition) }
end

other.join

# Karafka must have gotten back and consumed from every partition it lost
assert_equal(
  DT[:revoked].uniq.sort,
  DT[:reclaimed].uniq.sort,
  [DT[:revoked], DT[:reclaimed]]
)

# This ensures we do not skip over offsets
DT[:all].each do |partition, offsets|
  sorted = offsets.uniq.sort
  previous = sorted.first - 1

  sorted.each do |offset|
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
  sorted = counters.uniq.sort
  previous = sorted.first - 1

  sorted.each do |count|
    assert_equal(
      previous + 1,
      count,
      [previous, count, partition]
    )

    previous = count
  end
end
