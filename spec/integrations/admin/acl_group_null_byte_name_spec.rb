# frozen_string_literal: true

# Karafka::Admin::Acl.create should raise for a group resource name with a null byte instead of
# creating the rule on the group named by the part before it.

setup_karafka

principal = "User:#{DT.uuid}"

def build_acl(name, principal)
  Karafka::Admin::Acl.new(
    resource_type: :group,
    resource_name: name,
    resource_pattern_type: :literal,
    principal: principal,
    operation: :read,
    permission_type: :allow
  )
end

begin
  Karafka::Admin::Acl.create(build_acl("#{DT.group}\0x", principal))
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("resource_name")

assert_equal [], Karafka::Admin::Acl.describe(build_acl(DT.group, principal))
