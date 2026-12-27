# frozen_string_literal: true

# Each swarm node builds its own client after the fork. Batch polling should work in all of them:
# every node should drain prefetched messages and each partition should be consumed in order, with
# no gap.

PARTITIONS = 4
PER_PARTITION = 300

setup_karafka do |config|
  config.swarm.nodes = 2
  config.max_messages = 50
  config.kafka[:"max.partition.fetch.bytes"] = 1_024
end

track_drains

READER, WRITER = IO.pipe

class Consumer < Karafka::BaseConsumer
  def consume
    # Lets librdkafka prefetch and the other node join
    sleep(0.2)

    drained = DT[:drains].sum
    offsets = messages.map(&:offset).join(",")
    # Below the pipe atomic write limit, so lines of the nodes do not mix
    WRITER.syswrite("#{Process.pid}:#{drained}:#{partition}:#{offsets}\n")
  end
end

draw_topics do
  topic DT.topic do
    partitions PARTITIONS
  end
end

draw_routes(create_topics: false) do
  topic DT.topic do
    consumer Consumer
  end
end

PARTITIONS.times do |partition|
  produce_many(DT.topic, DT.uuids(PER_PARTITION), partition: partition)
end

# Karafka closes its default producer before the fork
producer = WaterDrop::Producer.new do |producer_config|
  producer_config.kafka = Karafka::Setup::AttributesMap.producer(Karafka::App.config.kafka.dup)
end

batches = Hash.new { |h, k| h[k] = [] }
drained = Hash.new(0)
produced = PER_PARTITION

deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120

start_karafka_and_wait_until(mode: :swarm) do
  next true if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

  # The node that joins second may find everything consumed, so we keep producing
  if drained.count { |_, count| count.positive? } < 2
    PARTITIONS.times do |partition|
      producer.produce_many_sync(
        Array.new(50) { { topic: DT.topic, partition: partition, payload: "1" } }
      )
    end

    produced += 50
  end

  while READER.wait_readable(0.5)
    pid, count, partition, offsets = READER.gets.strip.split(":")
    drained[pid] = count.to_i
    batches[[pid, partition.to_i]] << offsets.split(",").map(&:to_i)
  end

  drained.count { |_, count| count.positive? } == 2 &&
    PARTITIONS.times.all? do |partition|
      batches.select { |(_, number), _| number == partition }.values.flatten.max == produced - 1
    end
end

producer.close

assert_equal 2, drained.count { |_, count| count.positive? }

PARTITIONS.times do |partition|
  offsets = batches.select { |(_, number), _| number == partition }.values.flatten

  assert_equal (0...produced).to_a, offsets.uniq.sort
end

# No batch has a gap inside
batches.each_value do |partition_batches|
  partition_batches.each { |batch| assert_equal (batch.first..batch.last).to_a, batch }
end
