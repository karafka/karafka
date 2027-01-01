# frozen_string_literal: true

# karafka groups align should keep a group config set on the cluster that is not declared, and
# delete it only with --delete-undeclared

setup_karafka

group_id = DT.group

resource = Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
resource.set("consumer.heartbeat.interval.ms", 6_000)
Karafka::Admin::Configs.alter(resource)

Karafka::App.declaratives.draw do
  consumer_group group_id do
    config "consumer.session.timeout.ms" => 60_000
  end
end

# Group configs reach the describe result with a short delay
assert_overrides = lambda do |expected|
  overrides = nil

  100.times do
    overrides = Karafka::Admin::Configs
      .describe(Karafka::Admin::Configs::Resource.new(type: :group, name: group_id))
      .first
      .configs
      .select { |config| config.source == :group_config }
      .to_h { |config| [config.name, config.value] }

    break if overrides == expected

    sleep(0.1)
  end

  assert_equal expected, overrides
end

assert_overrides.call({ "consumer.heartbeat.interval.ms" => "6000" })

ARGV[0] = "groups"
ARGV[1] = "align"

capture_stdout { Karafka::Cli.start }

assert_overrides.call(
  { "consumer.heartbeat.interval.ms" => "6000", "consumer.session.timeout.ms" => "60000" }
)

ARGV[2] = "--delete-undeclared"

capture_stdout { Karafka::Cli.start }

assert_overrides.call({ "consumer.session.timeout.ms" => "60000" })
