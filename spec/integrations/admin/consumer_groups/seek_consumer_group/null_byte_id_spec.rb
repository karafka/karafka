# frozen_string_literal: true

# Karafka::Admin.seek_consumer_group should raise for a consumer group id with a null byte
# instead of moving the offsets of the consumer group named by the part before it.

setup_karafka

Karafka::Admin.create_topic(DT.topic, 2, 1)
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 3, 1 => 5 } })

begin
  Karafka::Admin.seek_consumer_group("#{DT.group}\0x", { DT.topic => { 0 => 7, 1 => 9 } })
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("group_ids")

assert_equal(
  { DT.topic => { 0 => 3, 1 => 5 } },
  Karafka::Admin.read_committed_offsets([DT.group]).fetch(DT.group)
)
