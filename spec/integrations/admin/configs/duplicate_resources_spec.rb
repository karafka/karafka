# frozen_string_literal: true

# Karafka::Admin::Configs.describe and .alter should reject a resource (same type and name) given
# more than once with Karafka::Errors::InvalidArgumentError that names it, before any request goes
# out. The same name under two types (topic and broker) stays a valid request.

setup_karafka

topic = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.topic)
duplicate = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.topic)

error = nil
begin
  Karafka::Admin::Configs.describe(topic, duplicate)
rescue Karafka::Errors::InvalidArgumentError => e
  error = e
end

assert error.is_a?(Karafka::Errors::InvalidArgumentError)
assert error.message.include?(DT.topic)

error = nil
begin
  Karafka::Admin::Configs.alter(topic, duplicate)
rescue Karafka::Errors::InvalidArgumentError => e
  error = e
end

assert error.is_a?(Karafka::Errors::InvalidArgumentError)
assert error.message.include?(DT.topic)

# A non-adjacent duplicate names the first repeated resource, not the one between the copies
other = Karafka::Admin::Configs::Resource.new(type: :topic, name: DT.uuid)
error = nil
begin
  Karafka::Admin::Configs.describe(topic, other, topic)
rescue Karafka::Errors::InvalidArgumentError => e
  error = e
end

assert error.message.include?(DT.topic)
assert !error.message.include?(DT.uuid)

# The same name under two types is valid: one describe of topic "1" and broker "1" returns both.
# Topic "1" is removed in an ensure so a failed check does not leave it for the naming check.
begin
  Karafka::Admin.create_topic("1", 1, 1)
rescue Rdkafka::RdkafkaError => e
  raise unless e.code == :topic_already_exists
end

begin
  results = Karafka::Admin::Configs.describe(
    Karafka::Admin::Configs::Resource.new(type: :topic, name: "1"),
    Karafka::Admin::Configs::Resource.new(type: :broker, name: "1")
  )

  assert_equal 2, results.size
  assert results.map(&:type).include?(:topic)
  assert results.map(&:type).include?(:broker)
ensure
  Karafka::Admin.delete_topic("1")
end
