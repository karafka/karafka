# frozen_string_literal: true

# Karafka::Admin.rename_consumer_group should raise for a new name with a null byte instead of
# copying the offsets to the consumer group named by the part before it and deleting the previous
# consumer group.

setup_karafka

Karafka::Admin.create_topic(DT.topic, 2, 1)
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 3, 1 => 5 } })

new_name = "#{DT.group}-new"

begin
  Karafka::Admin.rename_consumer_group(DT.group, "#{new_name}\0x", [DT.topic])
rescue Karafka::Errors::InvalidConfigurationError => e
  DT[:error] = e
end

assert DT[:error].message.include?("group_ids")

results = Karafka::Admin.read_committed_offsets([DT.group, new_name])

assert_equal({ DT.topic => { 0 => 3, 1 => 5 } }, results.fetch(DT.group))
assert_equal({}, results.fetch(new_name))
