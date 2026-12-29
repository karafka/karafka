# frozen_string_literal: true

# librdkafka can assign an eager member's partitions again without revoking them first: a
# metadata change of a subscribed topic while the member waits for its assign call makes it
# rejoin without a revoke. The second assign restarts the fetch from the committed offset,
# behind what was already taken. Karafka must not hand over a batch that goes back in offsets,
# nor hand over again what it already took under the previous assignment.
#
# The client is driven by hand next to a second raw member, so the order of the group events
# is under control.

setup_karafka do |config|
  config.max_messages = 10_000
  config.max_wait_time = 1_000
  config.kafka[:"partition.assignment.strategy"] = "range"
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 1_000
end

draw_routes do
  subscription_group do
    topic DT.topics[0] do
      consumer Class.new(Karafka::BaseConsumer)
      config(partitions: 2)
    end

    topic DT.topics[1] do
      consumer Class.new(Karafka::BaseConsumer)
      config(partitions: 1)
    end
  end
end

TOPIC = DT.topics[0]
OTHER = DT.topics[1]

events = []

Karafka.monitor.subscribe("rebalance.partitions_assigned") { events << :assigned }
# Only a revoke from librdkafka publishes this one. Karafka publishes `partitions_revoked` on its
# own when librdkafka sends no revoke
Karafka.monitor.subscribe("rebalance.partitions_revoke") { events << :revoke }

subscription_group = Karafka::App.subscription_groups.values.flatten.first
client = Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true })

taken = Hash.new { |hash, partition| hash[partition] = [] }
steps_back = 0

# One batch, as the listener takes it: messages of the batch are marked as consumed afterwards
batch = lambda do
  buffer = client.batch_poll

  buffer.each do |topic, partition, messages|
    next unless topic == TOPIC
    next if messages.empty?

    offsets = messages.map(&:offset)
    steps_back += offsets.each_cons(2).count { |previous, current| current <= previous }
    taken[partition].concat(offsets)
    client.store_offset(messages.last)
  end
end

other_events = []
listener = Class.new do
  define_method(:on_partitions_assigned) { |_| other_events << :assigned }
  define_method(:on_partitions_revoked) { |_| other_events << :revoked }
end
# The raw member subscribes to one topic only, so it does not rejoin on the other one's changes
other_config = Rdkafka::Config.new(
  Karafka::Setup::AttributesMap.consumer(
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "group.id": subscription_group.kafka[:"group.id"],
    "auto.offset.reset": "earliest",
    "enable.auto.offset.store": false,
    "partition.assignment.strategy": "range",
    "heartbeat.interval.ms": 1_000
  )
)
other_config.consumer_rebalance_listener = listener.new
other = other_config.consumer

# Polls the raw member until the condition holds, then fails on a timeout
poll_other_until = lambda do |&condition|
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
  other.poll(100) until condition.call || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  assert(condition.call, "the raw member did not reach the expected rebalance state in time")
end

# Polls the client in batches until the condition holds, then fails on a timeout
poll_client_until = lambda do |&condition|
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
  batch.call until condition.call || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  assert(condition.call, "the client did not reach the expected rebalance state in time")
end

produce_many(TOPIC, DT.uuids(50), partition: 0)
produce_many(TOPIC, DT.uuids(50), partition: 1)

# 1. The client joins first, so it leads the group, then the raw member joins
poll_client_until.call { events.include?(:assigned) }
other.subscribe(TOPIC)
other_assigned = other_events.size
10.times do
  batch.call
  other.poll(100)
end
assert(other_events.size > other_assigned)
assert_equal(:assigned, events.last)
client.commit_offsets!

DT[:stop_trickle] = false
trickle = Thread.new do
  until DT[:stop_trickle]
    produce(TOPIC, "", partition: 0)
    produce(TOPIC, "", partition: 1)
    sleep(0.02)
  end
end

# 2. A metadata change: the client revokes and rejoins. We serve the raw member until the
#    generation completes and stop polling the client right after its revoke, so its assign is
#    queued and it waits for the assign call
Karafka::Admin.create_partitions(OTHER, 2)
revokes = events.count(:revoke)
poll_client_until.call { events.count(:revoke) > revokes }
other_assigned = other_events.count(:assigned)
poll_other_until.call { other_events.count(:assigned) > other_assigned }
sleep(1)

# 3. Another metadata change while the client waits for its assign call: it rejoins with no
#    revoke. The raw member gets a revoke we do not serve yet, so the next generation waits
Karafka::Admin.create_partitions(OTHER, 3)
sleep(5)

# 4. The client serves the stale assign and takes messages under it
first_stale = events.size
3.times { batch.call }

# 5. The raw member rejoins half way through the next batch of the client: the next generation
#    completes and the client gets an assign with no revoke before it
other_thread = Thread.new do
  sleep(0.5)
  other_assigned = other_events.count(:assigned)
  poll_other_until.call { other_events.count(:assigned) > other_assigned }
end
5.times { batch.call }
other_thread.join
3.times { batch.call }
DT[:stop_trickle] = true
trickle.join

# The scenario happened: two assigns in a row, with no revoke from librdkafka between them
assert_equal(%i[assigned assigned], events[first_stale..].first(2))

duplicates = taken.sum { |_, offsets| offsets.size - offsets.uniq.size }
missing = taken.sum do |_, offsets|
  unique = offsets.uniq.sort
  (unique.first..unique.last).count - unique.size
end

assert_equal(0, steps_back, "a batch went back in offsets")
assert_equal(0, duplicates, "messages taken under the previous assignment were handed over again")
assert_equal(0, missing, "messages were skipped")

other.close
client.stop
