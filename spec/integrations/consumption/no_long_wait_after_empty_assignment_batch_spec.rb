# frozen_string_literal: true

# When the batch that gets the assignment ends at its deadline before any message arrives, the
# next batch should end on its first message. The first message of the assignment should not wait
# the full `max_wait_time` while a steady trickle of messages keeps every poll busy.

setup_karafka do |config|
  config.max_messages = 1_000
  config.max_wait_time = 5_000
  config.shutdown_timeout = 60_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed_at] << Time.now.to_f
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

Karafka.monitor.subscribe("rebalance.partitions_assigned") { DT[:assigned] = true }

Karafka.monitor.subscribe("connection.listener.fetch_loop.received") do |event|
  next unless DT.key?(:assigned)
  next if DT.key?(:trickle_started_at)
  next unless event[:messages_buffer].size.zero?

  DT[:trickle_started_at] = Time.now.to_f

  Thread.new do
    loop do
      produce(DT.topic, "0", partition: 0)
      produce(DT.topic, "1", partition: 1)
      sleep(0.1)
    rescue WaterDrop::Errors::ProducerClosedError
      break
    end
  end
end

start_karafka_and_wait_until do
  DT[:consumed_at].any?
end

waited = DT[:consumed_at].first - DT[:trickle_started_at]

assert waited < 2.5, waited
