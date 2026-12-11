# frozen_string_literal: true

# Karafka::Admin.create_topic should raise for a topic name with a null byte instead of creating
# the topic named by the part before it.

setup_karafka

begin
  Karafka::Admin.create_topic("#{DT.topic}\0x", 2, 1)
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("topic_names")

names = Karafka::Admin.cluster_info.topics.map { |topic| topic[:topic_name] }

assert_equal false, names.include?(DT.topic)
