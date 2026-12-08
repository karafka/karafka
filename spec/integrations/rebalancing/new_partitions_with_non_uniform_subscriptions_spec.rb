# frozen_string_literal: true

# When subscription groups of one consumer group subscribe to different topics (non-uniform
# subscriptions, classic protocol) and partitions are added to a topic that the group leader does
# not consume, the new partitions should get assigned to the subscription group that consumes it.
#
# The group leader assigns partitions for the whole group, so it has to notice partition changes
# of topics that only other members subscribe to. Otherwise no rebalance happens and the new
# partitions stay unassigned (confluentinc/librdkafka#4533).
#
# Subscription group of topic A joins first and becomes the leader. Subscription group of topic B
# joins only once A is assigned, so the group is stable and the coordinator keeps the existing
# leader when B joins.

setup_karafka

def assigned_partitions(topic_name)
  Karafka::App.assignments.find { |topic, _| topic.name == topic_name }&.last&.sort || []
end

Karafka::Connection::ConsumerGroups::Client.prepend(
  Module.new do
    private

    def build_consumer
      if @subscription_group.subscriptions.include?(DT.topics[1])
        sleep(0.1) until assigned_partitions(DT.topics[0]) == [0] || Karafka::App.done?
      end

      super
    end
  end
)

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

Karafka.monitor.subscribe("rebalance.partitions_assigned") do |event|
  DT[:assignments] << event[:tpl].to_h.transform_values { |tps| tps.map(&:partition) }
end

draw_routes do
  subscription_group :leader do
    topic DT.topics[0] do
      consumer Consumer
    end
  end

  subscription_group :follower do
    topic DT.topics[1] do
      consumer Consumer
    end
  end
end

partitions_adder = Thread.new do
  deadline = Time.now + 120

  sleep(0.1) until assigned_partitions(DT.topics[1]) == [0] || Time.now > deadline

  next unless assigned_partitions(DT.topics[1]) == [0]

  Karafka::Admin.create_partitions(DT.topics[1], 3)

  DT[:partitions_added_at] = Time.now
end

start_karafka_and_wait_until do
  DT[:follower_partitions] = assigned_partitions(DT.topics[1])

  next true if DT[:follower_partitions] == [0, 1, 2]

  # Thread state first: the adder may set the key and exit between the two reads
  adder_done = !partitions_adder.alive?

  next adder_done unless DT.key?(:partitions_added_at)

  # Well past the 5 seconds of `topic.metadata.refresh.interval.ms` Karafka sets by default
  Time.now - DT[:partitions_added_at] > 60
end

assert_equal [0, 1, 2], DT[:follower_partitions], DT[:assignments]
