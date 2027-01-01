# frozen_string_literal: true

# Kafka Streams group configs and configs of the other group type should be rejected when
# declared, in the declaratives and in routing

setup_karafka

{
  consumer_group: "streams.num.standby.replicas",
  share_group: "consumer.session.timeout.ms"
}.each do |type, name|
  Karafka::App.declaratives.draw do
    public_send(type, DT.uuid) do
      config name => 1
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[type] = e.message
end

assert DT[:consumer_group].include?("Kafka Streams group configs are not supported")
assert DT[:share_group].include?("is not a config of this group type")

begin
  draw_routes(create_topics: false) do
    consumer_group DT.group do
      group_config "share.record.lock.duration.ms" => 40_000

      topic DT.topic do
        consumer Karafka::BaseConsumer
      end
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:routing] = e.message
end

assert DT[:routing].include?("is not a config of this group type")
