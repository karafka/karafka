# frozen_string_literal: true

# A static member fenced by another consumer with the same group.instance.id gets a fatal
# fenced_instance_id error. Its librdkafka handle is then unusable, so Karafka should raise, reset
# the client and consume again once the member that fenced it is gone. With the classic protocol,
# Karafka rejoining after the reset fences that other member in turn.

FENCED_POLL_ERROR = ["connection.client.poll.error", :fenced_instance_id].freeze

setup_karafka(allow_errors: true) do |config|
  config.kafka[:"group.instance.id"] = "#{DT.group}-static"
  config.kafka[:"session.timeout.ms"] = 10_000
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

fenced_at = nil

start_karafka_and_wait_until do
  sleep(0.5)

  if fenced_at.nil? && (before - DT[:consumed]).empty?
    # Joins with the same group.instance.id, which fences the Karafka member. Once Karafka resets
    # and rejoins, it fences this consumer in turn
    kafka = Karafka::App.subscription_groups.values.flatten.first.kafka
    rogue = Rdkafka::Config.new(kafka.merge("client.id": "rogue")).consumer
    rogue.subscribe(DT.topic)
    deadline = Time.now + 30

    begin
      rogue.poll(500) while Time.now < deadline
    rescue Rdkafka::RdkafkaError => e
      raise unless e.code == :fenced_instance_id

      DT[:rogue_fenced] = true
    end

    rogue.close

    fenced_at = Time.now
    produce_many(DT.topic, after)
  end

  fenced_at && ((after - DT[:consumed]).empty? || Time.now - fenced_at > 90)
end

assert DT[:errors].include?(FENCED_POLL_ERROR)
assert DT[:errors].include?(["connection.listener.fetch_loop.error", :fenced_instance_id])
assert DT.key?(:rogue_fenced)
assert_equal [], after - DT[:consumed]
