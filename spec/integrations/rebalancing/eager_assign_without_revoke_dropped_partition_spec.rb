# frozen_string_literal: true

# The sibling of the eager-assign-without-revoke scenario where the second assign does not only
# re-list owned partitions but also takes some of them away: librdkafka clears the old assignment
# with no rebalance callback, so Karafka gets no revoke for the partitions it loses. It must then
# drop their buffered messages and report them in the revoked partitions, so the revoked jobs run
# for them as after a regular revocation.
#
# A third member joins while the client waits for its assign call, so the next range assignment
# moves the client's partitions to it. The client is driven by hand next to two raw members, so
# the order of the group events is under control.
#
# What this spec pins is the revoked reporting. Whether the batch served under the second assign
# still holds messages of the lost partitions depends on fetches in flight when librdkafka
# purges them for the rejoin, so it cannot be made reliable here: the dropping of those messages
# is proven in the buffer cleaner and client unit specs.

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
      config(partitions: 4)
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
# TOPIC partitions of each assign, so we can see what the second assign took away
assigns = []
# What the rebalance manager reported as revoked after each batch of the double-assign window
recording = false
revoked_reports = []

Karafka.monitor.subscribe("rebalance.partitions_assigned") do |event|
  events << :assigned
  assigns << (event[:tpl].to_h[TOPIC] || []).map(&:partition)
end

Karafka.monitor.subscribe("rebalance.partitions_revoked") { events << :revoked }

subscription_group = Karafka::App.subscription_groups.values.flatten.first
client = Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true })

# One batch, as the listener takes it: messages of the batch are marked as consumed afterwards.
# Offsets are stored only for the partitions we own: storing under a lost partition raises and
# would hide the revoked reporting assertion on master
batch = lambda do
  buffer = client.batch_poll
  revoked_reports << client.rebalance_manager.revoked_partitions.dup if recording

  owned = (client.assignment.to_h[TOPIC] || []).map(&:partition)

  buffer.each do |topic, partition, messages|
    next unless topic == TOPIC
    next if messages.empty?

    client.store_offset(messages.last) if owned.include?(partition)
  end
end

other_events = []
listener = Class.new do
  define_method(:on_partitions_assigned) { |_| other_events << :assigned }
  define_method(:on_partitions_revoked) { |_| other_events << :revoked }
end

# The raw members subscribe to one topic only, so they do not rejoin on the other one's changes.
# Their client ids order them in the range assignment around the client, whose id starts with
# the "it-" prefix of the integration topics.
other_config = Rdkafka::Config.new(
  Karafka::Setup::AttributesMap.consumer(
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "group.id": subscription_group.kafka[:"group.id"],
    "client.id": "z-other",
    "auto.offset.reset": "earliest",
    "enable.auto.offset.store": false,
    "partition.assignment.strategy": "range",
    "heartbeat.interval.ms": 1_000
  )
)
other_config.consumer_rebalance_listener = listener.new
other = other_config.consumer

newcomer = Rdkafka::Config.new(
  Karafka::Setup::AttributesMap.consumer(
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "group.id": subscription_group.kafka[:"group.id"],
    "client.id": "a-newcomer",
    "auto.offset.reset": "earliest",
    "enable.auto.offset.store": false,
    "partition.assignment.strategy": "range",
    "heartbeat.interval.ms": 1_000
  )
).consumer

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

4.times { |partition| produce_many(TOPIC, DT.uuids(50), partition: partition) }
produce_many(OTHER, DT.uuids(10))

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
    4.times { |partition| produce(TOPIC, "", partition: partition) }
    sleep(0.02)
  end
end

# 2. A metadata change: the client revokes and rejoins. We serve the raw member until the
#    generation completes and stop polling the client right after its revoke, so its assign is
#    queued and it waits for the assign call
Karafka::Admin.create_partitions(OTHER, 2)
revoked = events.count(:revoked)
poll_client_until.call { events.count(:revoked) > revoked }
other_assigned = other_events.count(:assigned)
poll_other_until.call { other_events.count(:assigned) > other_assigned }
sleep(1)

# 3. Another metadata change while the client waits for its assign call: it rejoins with no
#    revoke. The newcomer joins the topic too and keeps polling, so the next generation gives it
#    the client's leading partitions. The raw member gets a revoke we do not serve yet, so the
#    generation waits for it
Karafka::Admin.create_partitions(OTHER, 3)
DT[:stop_newcomer] = false
newcomer_thread = Thread.new do
  newcomer.subscribe(TOPIC)
  until DT[:stop_newcomer]
    newcomer.poll(100)
  end
end
sleep(5)

# 4. The client serves the stale assign and takes messages under it
first_stale = events.size
recording = true
3.times { batch.call }

# 5. The raw member rejoins half way through the next batch of the client: the generation
#    completes and the client gets an assign with no revoke before it that takes partitions away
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
DT[:stop_newcomer] = true
newcomer_thread.join

# The scenario happened: two assigns in a row with no revoke between them, and the second one
# took at least one TOPIC partition away
assert_equal(%i[assigned assigned], events[first_stale..].first(2))
lost = assigns[-2] - assigns[-1]
assert(lost.any?, "the second assign did not take any TOPIC partition away")

reported = revoked_reports.each_with_object([]) { |report, all| all.concat(report[TOPIC] || []) }
assert_equal(
  lost.sort,
  (lost & reported).sort,
  "partitions taken away without a revoke were not reported as revoked"
)

other.close
newcomer.close
client.stop
