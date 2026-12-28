# frozen_string_literal: true

# An ACL bound to a specific host should be returned by `Acl.all` next to the rules bound to the
# `*` host, because `Acl.all` describes all the ACLs on the cluster.

setup_karafka

uuid = DT.uuid
acl = Karafka::Admin::Acl.new(
  resource_type: :topic,
  resource_name: uuid,
  resource_pattern_type: :literal,
  principal: "User:#{uuid}",
  host: "10.1.2.3",
  operation: :read,
  permission_type: :allow
)

Karafka::Admin::Acl.create(acl)

found = nil
20.times do
  found = Karafka::Admin::Acl.all.find { |entry| entry.resource_name == uuid }
  break if found

  sleep(1)
end

assert(!found.nil?, "The ACL rule bound to 10.1.2.3 is missing from Acl.all")
assert_equal("10.1.2.3", found.host)

Karafka::Admin::Acl.delete(acl)
