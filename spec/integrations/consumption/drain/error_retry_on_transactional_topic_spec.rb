# frozen_string_literal: true

# When a batch of a transactional topic with `read_committed` raises once, the partition is paused
# and sought back to the first message of that batch. After the retry, the partition comes back
# through a drain, and a transaction marker puts its position one past the last message. This is
# where the drain seeks in normal operation, so only the failed batch may be delivered again and
# nothing may be skipped after it.
#
# The drain plans a seek only when it takes the first message after the retry. When the blocking
# poll takes it, there is nothing to align. So a message of the other partition waits for that
# poll, and the drain after it is held until the messages of the retried partition are fetched.

PER_TRANSACTION = 20
TRANSACTIONS = 3

setup_karafka(allow_errors: %w[consumer.consume.error]) do |config|
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.kafka[:"isolation.level"] = "read_committed"
end

track_drains

track_drain_seek_plans

def produce_transaction(partition, count)
  messages = DT.uuids(count).map do |payload|
    { topic: DT.topic, payload: payload, partition: partition }
  end

  Karafka::App.producer.transaction { Karafka::App.producer.produce_many_sync(messages) }
end

module HeldDrain
  private

  def drain(room, time_poll)
    if DT.key?(:failed) && !DT.key?(:held)
      DT[:held] = true
      sleep(3)
    end

    super
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(HeldDrain)

# Runs after the pause and before the resume, so nothing of the retried partition can be fetched
# before this message
Karafka.monitor.subscribe("consumer.consuming.retry") do
  produce_transaction(1, 1)
  sleep(3)
end

class Consumer < Karafka::BaseConsumer
  def consume
    offsets = messages.map(&:offset)
    DT[partition] << offsets

    return unless partition.zero?

    # Each transaction is produced after the previous one was consumed, so the failed batch starts
    # with the second one and the last one comes after the retry
    if offsets.last < PER_TRANSACTION
      produce_transaction(0, PER_TRANSACTION) if offsets.last == PER_TRANSACTION - 1
    elsif !DT.key?(:failed)
      DT[:failed] = DT[0].size - 1

      raise StandardError
    elsif !DT.key?(:followed)
      DT[:followed] = true
      produce_transaction(0, PER_TRANSACTION)
    end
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

produce_transaction(0, PER_TRANSACTION)

# Each transaction takes its messages and one marker offset
expected = (0...TRANSACTIONS).flat_map do |transaction|
  start = transaction * (PER_TRANSACTION + 1)
  (start...(start + PER_TRANSACTION)).to_a
end

start_karafka_and_wait_until do
  DT[0].flatten.last == expected.last && !DT[1].empty?
end

assert DT[:drains].any?(&:positive?)
assert(DT[:drain_alignments].any? { |partition, _| partition.zero? }, DT[:drain_alignments])

failed = DT[0][DT[:failed]]
assert_equal PER_TRANSACTION + 1, failed.first
assert_equal failed.first, DT[0][DT[:failed] + 1].first

batches = DT[0].dup
batches.delete_at(DT[:failed])

assert_equal expected, batches.flatten
assert_equal [0], DT[1].flatten
