# frozen_string_literal: true

# When a user subscriber raises on `rebalance.partitions_revoked`, Karafka must still drop the
# messages of the revoked partitions from the batch that the revoke interrupts, so a batch never
# hands over messages of partitions this client does not own.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoked.error]) do |config|
  config.max_messages = 100_000
  config.max_wait_time = 15_000
  config.kafka[:"partition.assignment.strategy"] = "range"
end

draw_routes do
  subscription_group do
    topic DT.topics[0] do
      consumer Class.new(Karafka::BaseConsumer)
      config(partitions: 2)
    end
  end
end

TOPIC = DT.topics[0]

raises = 0
errors = 0
lost = []

# Records the partitions this client is losing, then raises. Subscribed before the client exists,
# so on the buggy path it runs before Karafka's buffer cleaner and skips it.
Karafka.monitor.subscribe("rebalance.partitions_revoked") do |event|
  raises += 1
  event[:tpl].to_h.each_value do |partitions|
    partitions.each { |partition| lost << partition.partition }
  end
  raise StandardError, "raising revoked subscriber"
end

Karafka.monitor.subscribe("error.occurred") do |event|
  errors += 1 if event[:type] == "callbacks.rebalance.partitions_revoked.error"
end

subscription_group = Karafka::App.subscription_groups.values.flatten.first
client = Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true })

# A steady trickle keeps the batches filling, so the batch on which the revoke lands is still
# polling when it lands.
DT[:stop] = false
producer = Thread.new do
  loop do
    break if DT[:stop]

    produce(TOPIC, "x", partition: 0)
    produce(TOPIC, "x", partition: 1)
  rescue WaterDrop::Errors::ProducerClosedError, Rdkafka::ClosedProducerError
    break
  end
end

# 1. batch until the client owns both partitions. batch_poll always returns the same buffer object.
buffer = nil
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
buffer = client.batch_poll until client.rebalance_manager.assigned_partitions.key?(TOPIC) ||
    Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
assert(client.rebalance_manager.assigned_partitions.key?(TOPIC), "the client was never assigned")

other = Rdkafka::Config.new(
  Karafka::Setup::AttributesMap.consumer(
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "group.id": subscription_group.kafka[:"group.id"],
    "auto.offset.reset": "earliest",
    "enable.auto.offset.store": false,
    "partition.assignment.strategy": "range",
    "heartbeat.interval.ms": 1_000
  )
).consumer

# 2. once a batch is filling, a second member joins: the client gets revoked while that batch runs
helper = Thread.new do
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
  sleep(0.005) until buffer.size >= 100 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  DT[:buffered] = buffer.size
  other.subscribe(TOPIC)
  other.poll(5_000)
end

# 3. batch until the revoke lands, and keep the result of exactly that batch: it is the one whose
#    buffer Karafka had to clean while the raising subscriber interrupted the event flow
result = nil
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
until raises >= 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  result = client.batch_poll
  break if raises >= 1
end

# the revoke really happened during a batch
assert(raises >= 1, DT)
assert(!result.nil?, "no batch completed")

# Snapshot right away: the buffer object is reused and the teardown rebalances below would mutate
# it before the assertions run. The eager protocol revokes all partitions and assigns some back,
# so only partitions not given back may not have messages in the batch.
assigned_after = client.rebalance_manager.assigned_partitions.fetch(TOPIC, [])
truly_lost = lost.uniq - assigned_after
kept = []
result.each { |_topic, partition, messages, *| kept << partition unless messages.empty? }

helper.join
DT[:stop] = true
producer.join
other.close
client.stop

# the batch really filled before the revoke landed and the revoke really took partitions away
assert(DT[:buffered] >= 100, DT)
assert(truly_lost.any?, DT)

# Karafka dropped the revoked partitions' messages from the interrupted batch
assert((kept & truly_lost).empty?, DT)

# each raise was reported once
assert_equal(raises, errors)
