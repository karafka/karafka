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

# karafka query lags should print not_found for a consumer group or a topic that is neither routed
# nor in the cluster, and succeed for existing ones without any committed offsets

setup_karafka

draw_routes do
  consumer_group DT.groups[0] do
    topic DT.topics[0] do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end
end

Karafka::Admin.create_topic(DT.topics[1], 1, 1)

# In the cluster with a live member, but without committed offsets
consumer = setup_rdkafka_consumer("group.id": DT.groups[1])
consumer.subscribe(DT.topics[1])
consumer.poll(100) while consumer.assignment.empty?

def query(*args)
  karafka_query("lags", *args)
end

missing_group = "#{DT.groups[0]}-missing"
missing_topic = "#{DT.topics[0]}-missing"

{
  ["--group_id", missing_group] => missing_group,
  ["--group_id", missing_group, "--topic_name", DT.topics[0]] => missing_group,
  ["--topic_name", missing_topic] => missing_topic,
  ["--group_id", DT.groups[0], "--topic_name", missing_topic] => missing_topic
}.each do |args, value|
  result, status = query(*args)

  assert_equal 3, status
  assert_equal "not_found", result["error"]
  assert_equal({ "value" => value }, result["details"])
end

result, status = query("--group_id", DT.groups[1])

assert_equal 0, status
assert_equal [], result["data"]

result, status = query("--topic_name", DT.topics[1])

assert_equal 0, status
assert_equal [], result["data"]

result, = query("--group_id", DT.groups[1], "--topic_name", DT.topics[1])

assert_equal(
  [[DT.groups[1], DT.topics[1], -1, -1]],
  result["data"].map { |row| row.values_at("group_id", "topic_name", "offset_committed", "lag_committed") }
)

# Routed, without committed offsets
result, = query("--group_id", DT.groups[0])

assert_equal [-1], result["data"].map { |row| row["offset_committed"] }

consumer.close
