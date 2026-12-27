# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# Parallel segments should work correctly with dynamically matched topics from patterns

setup_karafka do |config|
  config.kafka[:"allow.auto.create.topics"] = true
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def consume
    segment_id = topic.group.segment_id

    messages.each do |message|
      DT[:assignments] << [message.key, segment_id, message.metadata.topic]
      DT[segment_id] << message.raw_payload
    end
  end
end

pattern_base = "it-parallel-segments-pattern-#{SecureRandom.hex(4)}"
topic_pattern = /#{pattern_base}-.*-topic/

draw_routes(create_topics: false) do
  consumer_group DT.group do
    parallel_segments(
      count: 2,
      partitioner: ->(message) { message.raw_key }
    )

    pattern(:parallel_pattern, topic_pattern) do
      consumer Consumer
    end
  end
end

# Generate unique keys that will be distributed deterministically
group0_keys = []
group1_keys = []

50.times do |i|
  key = "key-#{i}"

  # Determine which group this key will go to based on sum % 2
  if (key.to_s.sum % 2).zero?
    group0_keys << key
  else
    group1_keys << key
  end
end

# Take a subset of keys for each topic
topic1_group0_keys = group0_keys[0..9]
topic1_group1_keys = group1_keys[0..9]
topic2_group0_keys = group0_keys[10..19]
topic2_group1_keys = group1_keys[10..19]

# Keys both topics get: the same key has to reach the same segment in both of them. They span
# both segments, because shared keys confined to one segment would not catch a partitioner that
# ignored the key.
shared_group0_keys = group0_keys[20..22]
shared_group1_keys = group1_keys[20..22]
shared_keys = shared_group0_keys + shared_group1_keys

topic1_keys = topic1_group0_keys + topic1_group1_keys + shared_keys
topic2_keys = topic2_group0_keys + topic2_group1_keys + shared_keys

# Start Karafka and wait for pattern detection and message processing
start_karafka_and_wait_until do
  unless @created_topic1
    # Wait a bit for Karafka to initialize
    sleep(5)

    # Create first dynamically matched topic
    topic1 = "#{pattern_base}-first-topic"

    Karafka::Admin.create_topic(topic1, 1, 1)

    # Create and send messages to first topic
    messages1 = topic1_keys.map do |key|
      { topic: topic1, key: key, payload: "topic1-#{key}" }
    end

    Karafka::App.producer.produce_many_sync(messages1)

    @created_topic1 = true
    @topic1 = topic1
  end

  # Check if first topic's messages were processed
  first_topic_processed = DT[0].size + DT[1].size >= topic1_keys.size

  # Only create second topic after first is processed
  if first_topic_processed && !@created_topic2
    # Create second dynamically matched topic
    topic2 = "#{pattern_base}-second-topic"

    # Explicitly create the topic to avoid auto-creation race that triggers
    # TOPIC_ALREADY_EXISTS warnings when multiple produce requests hit Kafka
    # simultaneously before the topic exists.
    Karafka::Admin.create_topic(topic2, 1, 1)

    # Create and send messages to second topic
    messages2 = topic2_keys.map do |key|
      { topic: topic2, key: key, payload: "topic2-#{key}" }
    end

    # Produce messages to second topic
    Karafka::App.producer.produce_many_sync(messages2)

    @created_topic2 = true
    @topic2 = topic2
  end

  # Wait for every message of both topics, so the shared-key checks below never run on
  # partially consumed data
  first_topic_processed && @created_topic2 &&
    DT[0].size + DT[1].size >= topic1_keys.size + topic2_keys.size
end

# Verify that each segment received messages
assert !DT[0].empty?, "Segment 0 should have received messages"
assert !DT[1].empty?, "Segment 1 should have received messages"

# Verify that both topics were matched and consumed
topics = Karafka::App.routes.first.topics.map(&:name)
assert topics.include?(@topic1), "First topic should be matched and added to routing"
assert topics.include?(@topic2), "Second topic should be matched and added to routing"

# Extract assignments by topic and key
topic1_assignments = {}
topic2_assignments = {}

DT[:assignments].each do |key, segment_id, topic|
  if topic == @topic1
    topic1_assignments[key] = segment_id
  elsif topic == @topic2
    topic2_assignments[key] = segment_id
  end
end

# Verify consistent assignment of same keys across different topics
common_keys = topic1_assignments.keys & topic2_assignments.keys

assert_equal(
  shared_keys.sort,
  common_keys.sort,
  "Both topics should have consumed the same shared keys"
)

assert_equal(
  [0, 1],
  common_keys.map { |key| topic1_assignments[key] }.uniq.sort,
  "Shared keys should reach both segments, or the check below is too weak"
)

common_keys.each do |key|
  assert_equal(
    topic1_assignments[key],
    topic2_assignments[key],
    "Key #{key} should be assigned to the same segment in both topics"
  )
end

# Verify segment counts match expected distribution
segment0_topic1 = DT[:assignments].count { |_, segment, topic| segment == 0 && topic == @topic1 }
segment1_topic1 = DT[:assignments].count { |_, segment, topic| segment == 1 && topic == @topic1 }
segment0_topic2 = DT[:assignments].count { |_, segment, topic| segment == 0 && topic == @topic2 }
segment1_topic2 = DT[:assignments].count { |_, segment, topic| segment == 1 && topic == @topic2 }

# Distribution should match our pre-calculated key groups
assert_equal(
  topic1_group0_keys.size + shared_group0_keys.size,
  segment0_topic1,
  "Segment 0 received wrong number of messages for topic 1"
)

assert_equal(
  topic1_group1_keys.size + shared_group1_keys.size,
  segment1_topic1,
  "Segment 1 received wrong number of messages for topic 1"
)

assert_equal(
  topic2_group0_keys.size + shared_group0_keys.size,
  segment0_topic2,
  "Segment 0 received wrong number of messages for topic 2"
)

assert_equal(
  topic2_group1_keys.size + shared_group1_keys.size,
  segment1_topic2,
  "Segment 1 received wrong number of messages for topic 2"
)
