# frozen_string_literal: true

# Karafka::Admin.list_consumer_groups should return a consumer group id with UTF-8 non-ASCII
# characters as a UTF-8 String, so it compares equal to the id used to create it.

setup_karafka

non_ascii_id = "#{DT.group}-zażółć"

Karafka::Admin.create_topic(DT.topic, 1, 1)
produce_many(DT.topic, DT.uuids(2))
Karafka::Admin.seek_consumer_group(non_ascii_id, { DT.topic => { 0 => 1 } })

group = Karafka::Admin.list_consumer_groups.find { |g| g[:group_id] == non_ascii_id }

assert_not_equal nil, group
assert_equal Encoding::UTF_8, group[:group_id].encoding
assert_equal :empty, group[:state]
