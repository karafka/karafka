# frozen_string_literal: true

# Karafka::Admin.delete_topic should raise for a topic name with a null byte instead of deleting
# the topic named by the part before it.

setup_karafka

Karafka::Admin.create_topic(DT.topic, 2, 1)

begin
  Karafka::Admin.delete_topic("#{DT.topic}\0x")
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].is_a?(Karafka::Errors::InvalidArgumentError)
assert DT[:error].message.include?("topic_names")

names = Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] }

assert names.include?(DT.topic)
