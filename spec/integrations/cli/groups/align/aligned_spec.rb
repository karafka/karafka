# frozen_string_literal: true

# karafka groups align should set the declared consumer group and share group configs, and
# report no changes when run again

setup_karafka

consumer_group_id = DT.groups[0]
share_group_id = DT.groups[1]

Karafka::App.declaratives.draw do
  consumer_group consumer_group_id do
    config "consumer.session.timeout.ms" => 60_000
  end

  share_group share_group_id do
    config "share.record.lock.duration.ms" => 40_000
  end
end

ARGV[0] = "groups"
ARGV[1] = "align"
ARGV[2] = "--detailed-exitcode"

capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:first] = e.status
end

assert_equal 2, DT[:first]

expected = {
  consumer_group_id => { "consumer.session.timeout.ms" => "60000" },
  share_group_id => { "share.record.lock.duration.ms" => "40000" }
}

resources = expected.keys.map do |group_id|
  Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
end

overrides = nil

# Group configs reach the describe result with a short delay
100.times do
  overrides = Karafka::Admin::Configs.describe(resources).to_h do |resource|
    set = resource.configs.select { |config| config.source == :group_config }

    [resource.name, set.to_h { |config| [config.name, config.value] }]
  end

  break if overrides == expected

  sleep(0.1)
end

assert_equal expected, overrides

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:second] = e.status
end

assert_equal 0, DT[:second]
assert results.include?("no configurations to align")
