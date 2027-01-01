# frozen_string_literal: true

# karafka groups align should fail naming the group with a value out of bounds and apply no
# change, also to the valid groups

setup_karafka

valid_group_id = DT.groups[0]
invalid_group_id = DT.groups[1]

Karafka::App.declaratives.draw do
  consumer_group valid_group_id do
    config "consumer.session.timeout.ms" => 60_000
  end

  share_group invalid_group_id do
    config "share.record.lock.duration.ms" => 999_999_999
  end
end

ARGV[0] = "groups"
ARGV[1] = "align"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

assert_equal 1, DT[:status]
assert results.include?("share group #{invalid_group_id} has invalid configuration")
assert results.include?("group.share.max.record.lock.duration.ms")
assert !results.include?("consumer group #{valid_group_id} has invalid configuration")
assert !results.include?("Updated")

resources = [valid_group_id, invalid_group_id].map do |group_id|
  Karafka::Admin::Configs::Resource.new(type: :group, name: group_id)
end

Karafka::Admin::Configs.describe(resources).each do |resource|
  assert(resource.configs.none? { |config| config.source == :group_config })
end
