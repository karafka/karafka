# frozen_string_literal: true

# An ACL created for the `:group` resource type should be read back from the broker with the
# `:group` resource type, both via `describe` and `all`.

setup_karafka

uuid = DT.uuid
acl = Karafka::Admin::Acl.new(
  resource_type: :group,
  resource_name: uuid,
  resource_pattern_type: :literal,
  principal: "User:#{uuid}",
  operation: :read,
  permission_type: :allow
)

Karafka::Admin::Acl.create(acl)

# If this hangs it means something is not working as expected
sleep(1) until Karafka::Admin::Acl.describe(acl).size == 1

assert_equal %i[group], Karafka::Admin::Acl.describe(acl).map(&:resource_type)

found = nil
sleep(1) until (found = Karafka::Admin::Acl.all.find { |entry| entry.resource_name == uuid })

assert_equal :group, found.resource_type

Karafka::Admin::Acl.delete(acl)
