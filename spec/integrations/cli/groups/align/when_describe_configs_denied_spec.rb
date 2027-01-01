# frozen_string_literal: true

# karafka groups align should fail with a short message and no backtrace when describing the
# configs of a declared group is not allowed

setup_karafka

group_id = DT.group

acl = Karafka::Admin::Acl.new(
  resource_type: :group,
  resource_name: group_id,
  resource_pattern_type: :literal,
  principal: "User:ANONYMOUS",
  operation: :describe_configs,
  permission_type: :deny
)

Karafka::Admin::Acl.create(acl)

sleep(1) until Karafka::Admin::Acl.describe(acl).size == 1

Karafka::App.declaratives.draw do
  consumer_group group_id do
    config "consumer.session.timeout.ms" => 60_000
  end
end

ARGV[0] = "groups"
ARGV[1] = "align"

results = capture_stdout do
  Karafka::Cli.start
rescue SystemExit => e
  DT[:status] = e.status
end

Karafka::Admin::Acl.delete(acl)

assert_equal 1, DT[:status]
assert results.include?("Describing consumer groups and share groups configuration")
assert results.include?("group_authorization_failed")
assert !results.include?(".rb:")
