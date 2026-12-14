# frozen_string_literal: true

# karafka groups align should set group configs declared in routing with group_config for each
# group.id the consumer group uses, also one set on a topic

setup_karafka

group_id = DT.groups[0]
custom_group_id = DT.groups[1]

draw_routes(create_topics: false) do
  consumer_group group_id do
    group_config "consumer.session.timeout.ms" => 60_000

    topic DT.topics[0] do
      consumer Karafka::BaseConsumer
    end

    topic DT.topics[1] do
      consumer Karafka::BaseConsumer
      kafka("group.id": custom_group_id, inherit: true)
    end
  end
end

ARGV[0] = "groups"
ARGV[1] = "align"

capture_stdout { Karafka::Cli.start }

[group_id, custom_group_id].each do |id|
  configs = Karafka::Admin::Configs.describe(
    Karafka::Admin::Configs::Resource.new(type: :group, name: id)
  ).first.configs

  config = configs.find { |group_config| group_config.name == "consumer.session.timeout.ms" }

  assert_equal "60000", config.value
  assert_equal :group_config, config.source
end
