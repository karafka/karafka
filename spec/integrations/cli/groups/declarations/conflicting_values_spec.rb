# frozen_string_literal: true

# Declaring one group.id twice with different values should raise, also when one declaration
# comes from routing group_config. The same value declared twice should not.

setup_karafka

group_id = DT.group

Karafka::App.declaratives.draw do
  consumer_group group_id do
    config "consumer.session.timeout.ms" => 60_000
  end
end

draw_routes(create_topics: false) do
  consumer_group group_id do
    group_config "consumer.session.timeout.ms" => 60_000

    topic DT.topics[0] do
      consumer Karafka::BaseConsumer
    end
  end
end

begin
  Karafka::App.declaratives.draw do
    consumer_group group_id do
      config "consumer.session.timeout.ms" => 50_000
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:value_error] = e.message
end

assert DT[:value_error].include?("#{group_id}.details.consumer.session.timeout.ms")

begin
  Karafka::App.declaratives.draw do
    share_group group_id
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:type_error] = e.message
end

assert DT[:type_error].include?("#{group_id}.type")
