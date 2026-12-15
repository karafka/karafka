# frozen_string_literal: true

# Karafka::Admin.read_committed_offsets should raise for a consumer group id with a null byte
# instead of returning the offsets of the consumer group named by the part before it.

setup_karafka

Karafka::Admin.create_topic(DT.topic, 2, 1)
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 3, 1 => 5 } })

begin
  Karafka::Admin.read_committed_offsets([DT.group, "#{DT.group}\0x"])
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("group_ids")
