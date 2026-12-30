# frozen_string_literal: true

# Other threads can seek and pause partitions at any moment, also while a drain runs. However they
# interleave with polling, each seek should move the partition exactly to its target, a pause
# without an offset should not move it at all and nothing else should break the order of offsets.
#
# Each partition has its own thread that makes a few random operations in a row, waits until the
# last seek lands and starts again.

PARTITIONS = 4
CHUNKS = 6
CHUNK = 2_000
MAX_MESSAGES = 500
DURATION = 10
SEED = Random.new_seed % 100_000
# Seeks stay away from the end, so there is always something to consume after them
LAST_TARGET = CHUNK * (CHUNKS - 1)

setup_karafka(duplications_detection: false) do |config|
  config.concurrency = PARTITIONS
  config.max_messages = MAX_MESSAGES
end

track_drains

# Exposes the offset a seek to a time was resolved to
module TrackResolvedOffsets
  def offsets_for_times(...)
    super.tap do |list|
      Thread.current[:resolved] = list.to_h.values.flatten.first.offset
    end
  end
end

Rdkafka::Consumer.prepend(TrackResolvedOffsets)

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:client] = client
    DT[partition].concat(messages.map(&:offset))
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

# Times between the first and the last chunk, so seeks to them point to existing messages
times = Array.new(PARTITIONS) { [] }

CHUNKS.times do
  PARTITIONS.times do |partition|
    times[partition] << Time.now
    produce_many(DT.topic, DT.uuids(CHUNK), partition: partition)
  end
end

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# Only the batches already taken when a move was made can be consumed before it lands
def landing_range(move)
  move[:from]..(move[:to] + (MAX_MESSAGES * 2))
end

# Pauses where the partition is, so it should go on from the same place
def pause_and_resume(partition, random)
  DT[:client].pause(DT.topic, partition)
  sleep(random.rand * 0.01)
  DT[:client].resume(DT.topic, partition)
end

# Moves the partition in a random way
#
# @return [Hash] the target and how much was consumed before and after the call
def move(partition, random, times)
  from = DT[partition].size
  target = random.rand(LAST_TARGET)

  case random.rand(5)
  when 0..2
    DT[:client].seek(Karafka::Messages::Seek.new(DT.topic, partition, target))
  when 3
    time = times.first + (random.rand * (times[-2] - times.first))
    DT[:client].seek(Karafka::Messages::Seek.new(DT.topic, partition, time))
    target = Thread.current[:resolved]
  else
    DT[:client].pause(DT.topic, partition, target)
    DT[:client].resume(DT.topic, partition)
  end

  { target: target, from: from, to: DT[partition].size }
end

moves = Array.new(PARTITIONS) { [] }
lost = Queue.new

movers = Array.new(PARTITIONS) do |partition|
  Thread.new do
    random = Random.new(SEED + partition)
    consumed = DT[partition]

    sleep(0.05) until consumed.size > 100

    finish_at = now + DURATION

    while now < finish_at
      rand_moves = Array.new(random.rand(1..3)) do
        move(partition, random, times[partition]).tap do
          pause_and_resume(partition, random) if random.rand(2).zero?
          sleep(random.rand * 0.01) if random.rand(2).zero?
        end
      end

      last = rand_moves.last
      last[:last] = true
      moves[partition].concat(rand_moves)

      deadline = now + 15

      until consumed[last[:from]..].include?(last[:target])
        break lost << [partition, last] if now > deadline

        sleep(0.01)
      end

      pause_and_resume(partition, random)
      sleep(random.rand * 0.03)
    end
  end
end

start_karafka_and_wait_until do
  movers.none?(&:alive?)
end

# Raises if any of the threads failed
movers.each(&:join)

assert DT[:drains].any?(&:positive?)
assert lost.empty?, "seed #{SEED}, seeks that did not land: #{Array.new(lost.size) { lost.pop }}"

PARTITIONS.times do |partition|
  # Without many moves, this spec would not test anything
  assert moves[partition].size >= 10, "seed #{SEED}, #{moves[partition].size} moves"

  consumed = DT[partition].to_a
  pending = moves[partition].dup

  # Nothing moves the partition after the last seek of a round, so it has to land right away. The
  # partition could also get to its target later, only by going forward
  moves[partition].select { |move| move[:last] }.each do |move|
    assert(
      consumed[landing_range(move)].include?(move[:target]),
      "seed #{SEED}, partition #{partition} did not land after #{move}"
    )
  end

  consumed.each_cons(2).with_index(1) do |(previous, current), index|
    next if current == previous + 1

    # A break in the order has to be a seek that was requested and not one from long ago. A seek
    # that lands makes all the ones before it void
    landed = pending.index do |move|
      move[:target] == current && landing_range(move).cover?(index)
    end

    assert(
      !landed.nil?,
      "seed #{SEED}, partition #{partition} went from #{previous} to #{current} at #{index}"
    )

    pending.shift(landed + 1)
  end
end
