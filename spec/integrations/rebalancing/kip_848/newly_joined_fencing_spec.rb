# frozen_string_literal: true

# Test rebalancing with KIP-848 by verifying that new consumer joining with same group instance id
# should be fenced
#
# If new consumer is not fenced, it will run forever and spec will timeout
#
# Closing the fenced consumer fails and that failure is reported as a librdkafka.error. The fatal
# poll error is raised, so the listener fetch loop reports it and resets the client

GROUP_INSTANCE_ID = SecureRandom.uuid

setup_karafka(
  allow_errors: %w[
    connection.client.poll.error
    connection.listener.fetch_loop.error
    librdkafka.error
  ],
  consumer_group_protocol: true
) do |config|
  config.kafka[:"group.instance.id"] = GROUP_INSTANCE_ID
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errored] = event[:error]
end

class Consumer < Karafka::BaseConsumer
  def consume
  end
end

draw_topics do
  topic DT.topic do
    partitions 5
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
  end
end

produce(DT.topic, "1")

thread = Thread.new do
  consumer = Rdkafka::Config.new(
    Karafka::Setup::AttributesMap.consumer(
      "bootstrap.servers": Karafka::App.config.kafka[:"bootstrap.servers"],
      "group.id": Karafka::App.routes.first.id,
      "group.protocol": "consumer",
      "group.instance.id": "#{GROUP_INSTANCE_ID}_0",
      "auto.offset.reset": "earliest"
    )
  ).consumer

  consumer.subscribe(DT.topic)

  until DT.key?(:errored)
    next unless consumer.poll(1_000)

    DT[:balanced] = true
  end

  consumer.close
end

sleep(0.1) until DT.key?(:balanced)

sleep(1)

start_karafka_and_wait_until do
  DT.key?(:errored)
end

thread.join
