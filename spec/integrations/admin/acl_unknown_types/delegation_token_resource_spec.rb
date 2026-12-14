# frozen_string_literal: true

# Karafka should return an ACL rule on a delegation token resource with an `:unknown` resource
# type from `.all` and `.delete`, because librdkafka cannot decode the delegation token resource
# type

docker_available = system("docker --version > /dev/null 2>&1")
kafka_container_running = docker_available && system("docker exec kafka true > /dev/null 2>&1")

exit 0 unless docker_available && kafka_container_running

setup_karafka

principal = "User:#{DT.uuid}"
token = "tok-#{DT.uuid}"

add_cmd = "docker exec kafka kafka-acls --bootstrap-server 127.0.0.1:9092 --add " \
  "--allow-principal #{principal} --operation Describe --delegation-token #{token}"

assert(
  system(add_cmd, out: File::NULL, err: File::NULL),
  "Could not create the delegation token resource ACL rule"
)

sleep(1) until Karafka::Admin::Acl.all.any? { |entry| entry.principal == principal }

entries = Karafka::Admin::Acl.all.select { |entry| entry.principal == principal }
assert_equal(1, entries.size)

entry = entries.first
assert_equal(:unknown, entry.resource_type)
assert_equal(token, entry.resource_name)
assert_equal(:literal, entry.resource_pattern_type)
assert_equal(:describe, entry.operation)
assert_equal(:allow, entry.permission_type)
assert_equal("*", entry.host)

filter = Karafka::Admin::Acl.new(
  resource_type: :any,
  resource_name: nil,
  resource_pattern_type: :any,
  principal: principal,
  operation: :any,
  permission_type: :any
)

deleted = Karafka::Admin::Acl.delete(filter)
assert_equal(1, deleted.size)
assert_equal(:unknown, deleted.first.resource_type)
assert_equal(token, deleted.first.resource_name)

sleep(1) until Karafka::Admin::Acl.all.none? { |entry| entry.principal == principal }
