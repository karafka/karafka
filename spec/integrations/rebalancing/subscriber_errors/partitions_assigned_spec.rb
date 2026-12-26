# frozen_string_literal: true

# A user subscriber that raises on `rebalance.partitions_assigned` must not stop Karafka's own
# assign handling. The rebalance manager must still track the new assignment, so the batch that
# got the assignment ends early and the new partitions are used. The error is still reported.

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_assigned.error]) do |config|
  config.max_messages = 10_000
  config.max_wait_time = 1_000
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

# Raises on the assign event. Subscribed before the client exists, so on the buggy path it runs
# before Karafka's own assign handling and skips it.
Karafka.monitor.subscribe("rebalance.partitions_assigned") do
  raises += 1
  raise StandardError, "raising assigned subscriber"
end

Karafka.monitor.subscribe("error.occurred") do |event|
  errors += 1 if event[:type] == "callbacks.rebalance.partitions_assigned.error"
end

subscription_group = Karafka::App.subscription_groups.values.flatten.first
client = Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true })

produce_many(TOPIC, DT.uuids(10), partition: 0)
produce_many(TOPIC, DT.uuids(10), partition: 1)

# Poll in batches until the assignment reached the raising subscriber
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
client.batch_poll until raises >= 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

assert(raises >= 1, "the assigned subscriber never fired")

# Karafka's own assign handling ran despite the raise: the manager tracked both partitions and
# flagged the change, so the batch ends on the assignment. Read it before the next batch_poll,
# which clears the manager.
assert_equal({ TOPIC => [0, 1] }, client.rebalance_manager.assigned_partitions)
assert(client.rebalance_manager.changed?)

# Each raise was reported exactly once
assert_equal(raises, errors)

client.stop
