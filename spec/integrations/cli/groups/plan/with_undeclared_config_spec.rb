# frozen_string_literal: true

# karafka groups plan should keep a group config set on the cluster that is not declared, and list
# it for deletion only with --delete-undeclared

setup_karafka

group_id = DT.group

resource = Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
resource.set("consumer.heartbeat.interval.ms", 6_000)
resource.set("consumer.session.timeout.ms", 60_000)
Karafka::Admin::Configs.alter(resource)

expected = { "consumer.heartbeat.interval.ms" => "6000", "consumer.session.timeout.ms" => "60000" }
overrides = nil

# Group configs reach the describe result with a short delay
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

Karafka::App.declaratives.draw do
  consumer_group group_id do
    config "consumer.session.timeout.ms" => 60_000
  end
end

ARGV[0] = "groups"
ARGV[1] = "plan"
ARGV[2] = "--detailed-exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:kept] = e.status
end

assert_equal 0, DT[:kept]
assert !results.include?("consumer.heartbeat.interval.ms")

ARGV[3] = "--delete-undeclared"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:deleted] = e.status
end

assert_equal 2, DT[:deleted]
assert results.include?("consumer.heartbeat.interval.ms")
assert !results.include?("consumer.session.timeout.ms")

configs = Karafka::Admin::Configs.describe(
  Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
).first.configs

heartbeat = configs.find { |config| config.name == "consumer.heartbeat.interval.ms" }

assert_equal "6000", heartbeat.value
assert_equal :group_config, heartbeat.source
