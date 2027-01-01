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

expected = { "consumer.session.timeout.ms" => "60000" }

resources = [group_id, custom_group_id].map do |id|
  Karafka::Admin::Configs::Resource.new(type: :group, name: id)
end

overrides = nil

# Group configs reach the describe result with a short delay
100.times do
  overrides = Karafka::Admin::Configs.describe(resources).map do |resource|
    resource
      .configs
      .select { |config| config.source == :group_config }
      .to_h { |config| [config.name, config.value] }
  end

  break if overrides.all?(expected)

  sleep(0.1)
end

assert_equal [expected, expected], overrides
