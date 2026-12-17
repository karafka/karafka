# frozen_string_literal: true

# karafka groups plan should list the consumer group and share group configs to set, exit with 2
# with the detailed exit code and apply nothing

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
ARGV[1] = "plan"
ARGV[2] = "--detailed-exitcode"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 2, DT[:status]
assert results.include?("consumer group #{consumer_group_id}:")
assert results.include?("consumer.session.timeout.ms")
assert results.include?("share group #{share_group_id}:")
assert results.include?("share.record.lock.duration.ms")

resources = [consumer_group_id, share_group_id].map do |group_id|
  Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
end

Karafka::Admin::Configs.describe(resources).each do |resource|
  assert(resource.configs.none? { |config| config.source == :group_config })
end
