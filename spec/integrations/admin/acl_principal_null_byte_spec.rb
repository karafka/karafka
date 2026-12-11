# frozen_string_literal: true

# Karafka::Admin::Acl.create should raise for a principal with a null byte instead of granting
# the user named by the part before it.

setup_karafka

principal = "User:#{DT.uuid}"

def build_acl(principal)
  Karafka::Admin::Acl.new(
    resource_type: :topic,
    resource_name: DT.topic,
    resource_pattern_type: :literal,
    principal: principal,
    operation: :read,
    permission_type: :allow
  )
end

begin
  Karafka::Admin::Acl.create(build_acl("#{principal}\0x"))
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("principal")

assert_equal [], Karafka::Admin::Acl.describe(build_acl(principal))
