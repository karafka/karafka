# frozen_string_literal: true

# With KIP-848, a Karafka static member joining while an older member still uses its
# group.instance.id is refused with a fatal unreleased_instance_id error. The older member keeps
# working. Karafka should raise, reset the client and consume once the older member is gone.

GROUP_INSTANCE_ID = SecureRandom.uuid

REFUSED_RESET = ["connection.listener.fetch_loop.error", :unreleased_instance_id].freeze

setup_karafka(allow_errors: true, consumer_group_protocol: true) do |config|
  config.kafka[:"group.instance.id"] = GROUP_INSTANCE_ID
end

Karafka.monitor.subscribe("error.occurred") do |event|
  error = event[:error]
  code = error.respond_to?(:code) ? error.code : error.class.name
  DT[:errors] << [event[:type], code]
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.raw_payload }
  end
end

draw_routes(Consumer)

before = DT.uuids(10)
after = DT.uuids(10)
produce_many(DT.topic, before)

older = Thread.new do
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

  deadline = Time.now + 60

  # Stays until Karafka was refused and reset at least once
  until DT[:errors].include?(REFUSED_RESET) || Time.now > deadline
    DT[:older_consumed] << consumer.poll(500)&.payload
  end

  consumer.close
end

sleep(0.1) until DT[:older_consumed].compact.size >= before.size

left_at = nil

start_karafka_and_wait_until do
  if left_at.nil? && !older.alive?
    left_at = Time.now
    produce_many(DT.topic, after)
  end

  left_at && ((after - DT[:consumed]).empty? || Time.now - left_at > 90)
end

# Raises if the older member got an error, e.g. was fenced
older.join

assert DT[:errors].include?(["connection.client.poll.error", :unreleased_instance_id])
assert DT[:errors].include?(REFUSED_RESET)
assert_equal [], after - DT[:consumed]
