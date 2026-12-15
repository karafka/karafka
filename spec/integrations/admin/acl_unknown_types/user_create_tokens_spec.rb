# frozen_string_literal: true

# Karafka should return ACL entries that librdkafka cannot decode (here a USER resource with a
# CREATE_TOKENS operation) with `:unknown` fields from `.all`, `.describe` and `.delete`, next to
# the entries it can decode

docker_available = system("docker --version > /dev/null 2>&1")
kafka_container_running = docker_available && system("docker exec kafka true > /dev/null 2>&1")

exit 0 unless docker_available && kafka_container_running

setup_karafka

principal = "User:#{DT.uuid}"
user_principal = "User:bob-#{DT.uuid}"

add_cmd = "docker exec kafka kafka-acls --bootstrap-server 127.0.0.1:9092 --add " \
  "--allow-principal #{principal} --operation CreateTokens --user-principal #{user_principal}"

assert(
  system(add_cmd, out: File::NULL, err: File::NULL),
  "Could not create the USER resource / CreateTokens operation ACL rule"
)

sleep(1) until Karafka::Admin::Acl.all.any? { |entry| entry.principal == principal }

topic_name = DT.uuid
normal_acl = Karafka::Admin::Acl.new(
  resource_type: :topic,
  resource_name: topic_name,
  resource_pattern_type: :literal,
  principal: principal,
  operation: :all,
  permission_type: :allow
)

Karafka::Admin::Acl.create(normal_acl)

sleep(1) until Karafka::Admin::Acl.all.count { |entry| entry.principal == principal } == 2

acls = Karafka::Admin::Acl.all.select { |entry| entry.principal == principal }
assert_equal(2, acls.size)

unknown = acls.find { |entry| entry.resource_type == :unknown }

assert(!unknown.nil?, "The USER resource / CreateTokens operation entry is missing from Acl.all")

assert_equal(user_principal, unknown.resource_name)
assert_equal(:literal, unknown.resource_pattern_type)
assert_equal(:unknown, unknown.operation)
assert_equal(:allow, unknown.permission_type)
assert_equal("*", unknown.host)

normal = acls.find { |entry| entry.resource_type == :topic }

assert(!normal.nil?, "The decodable topic entry is missing from Acl.all")

assert_equal(topic_name, normal.resource_name)
assert_equal(:all, normal.operation)

filter = Karafka::Admin::Acl.new(
  resource_type: :any,
  resource_name: nil,
  resource_pattern_type: :any,
  principal: principal,
  operation: :any,
  permission_type: :any
)

described = Karafka::Admin::Acl.describe(filter)
assert_equal(2, described.size)
assert(described.any? { |entry| entry.resource_type == :unknown })
assert(described.any? { |entry| entry.resource_type == :topic })

deleted = Karafka::Admin::Acl.delete(filter)
assert_equal(2, deleted.size)
assert(deleted.any? { |entry| entry.resource_type == :unknown && entry.operation == :unknown })
assert(deleted.any? { |entry| entry.resource_type == :topic })

sleep(1) until Karafka::Admin::Acl.all.none? { |entry| entry.principal == principal }
