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

# karafka query lags should cover consumer groups that are not routed (with the topics they
# committed offsets for) and report the live consumer group state and the assigned member

setup_karafka

draw_routes do
  consumer_group DT.groups[0] do
    topic DT.topics[0] do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end
end

Karafka::Admin.create_topic(DT.topics[1], 1, 1)
produce_many(DT.topics[1], DT.uuids(5))

# A consumer group the application does not route, with a live member
consumer = setup_rdkafka_consumer("group.id": DT.groups[1])
consumer.subscribe(DT.topics[1])
consumer.poll(100) while consumer.assignment.empty?

tpl = Rdkafka::Consumer::TopicPartitionList.new
tpl.add_topic_and_partitions_with_offsets(DT.topics[1], 0 => 2)
consumer.commit(tpl, false)

def query(*args)
  ARGV.replace(["query", "lags", *args])
  output = Tempfile.create("query").tap { |file| file.sync = true }
  $stdout = output
  Karafka::Cli.start
  $stdout = STDOUT

  JSON.parse(File.read(output.path))
end

# Other specs share the cluster, so we read all the pages of all the consumer groups
def query_all
  (1..).each_with_object([]) do |page, rows|
    result = query("--page", page.to_s, "--per_page", "1000")
    rows.concat(result["data"])

    break rows unless result["meta"]["has_more"]
  end
end

def ours(result)
  result["data"].select { |row| DT.groups.first(2).include?(row["consumer_group_id"]) }
end

rows = ours("data" => query_all)

assert_equal 2, rows.size

routed, unrouted = rows.sort_by { |row| DT.groups.index(row["consumer_group_id"]) }

assert_equal(
  [DT.groups[0], DT.topics[0], -1, -1, nil],
  routed.values_at("consumer_group_id", "topic", "offset_committed", "lag_committed", "member")
)

assert_equal(
  [DT.groups[1], "stable", DT.topics[1], 0, 2, 3],
  unrouted.values_at(
    "consumer_group_id", "consumer_group_state", "topic", "partition",
    "offset_committed", "lag_committed"
  )
)

assert_equal consumer.member_id, unrouted["member"]["member_id"]
assert_equal %w[client_id host member_id], unrouted["member"].keys.sort

# The not routed consumer group alone, by its id
assert_equal [unrouted], query("--consumer_group_id", DT.groups[1])["data"]

consumer.close
