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

# karafka query lags filters should return only the matching consumer groups and topics, and no
# rows (not the other consumer groups lags) when the filters match nothing

setup_karafka

draw_routes do
  consumer_group DT.groups[0] do
    topic DT.topics[0] do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end

  consumer_group DT.groups[1] do
    topic DT.topics[1] do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end
end

produce_many(DT.topics[0], DT.uuids(3))
produce_many(DT.topics[1], DT.uuids(5))

Karafka::Admin.seek_consumer_group(DT.groups[0], { DT.topics[0] => { 0 => 1 } })
Karafka::Admin.seek_consumer_group(DT.groups[1], { DT.topics[1] => { 0 => 2 } })

# A consumer group that is not routed, with committed offsets on both topics
Karafka::Admin.seek_consumer_group(
  DT.groups[2],
  { DT.topics[0] => { 0 => 2 }, DT.topics[1] => { 0 => 4 } }
)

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

def summary(result)
  result["data"].map { |row| row.values_at("consumer_group_id", "topic", "lag_committed") }
end

# Without filters, other consumer groups of the cluster are included as well
assert_equal(
  [
    [DT.groups[0], DT.topics[0], 2],
    [DT.groups[1], DT.topics[1], 3],
    [DT.groups[2], DT.topics[0], 1],
    [DT.groups[2], DT.topics[1], 1]
  ].sort,
  summary("data" => query_all).select { |row| DT.groups.first(3).include?(row.first) }
)

assert_equal(
  [[DT.groups[1], DT.topics[1], 3]],
  summary(query("--consumer_group_id", DT.groups[1]))
)

# The not routed consumer group is limited to the topic as well
assert_equal(
  [[DT.groups[0], DT.topics[0], 2], [DT.groups[2], DT.topics[0], 1]],
  summary(query("--topic_name", DT.topics[0])).select { |row| DT.groups.first(3).include?(row.first) }
)

assert_equal [], summary(query("--consumer_group_id", "#{DT.groups[0]}-unknown"))
assert_equal [], summary(query("--topic_name", "#{DT.topics[0]}-unknown"))

# An explicit consumer group and topic pair is read even when not routed together
assert_equal(
  [[DT.groups[0], DT.topics[1], -1]],
  summary(query("--consumer_group_id", DT.groups[0], "--topic_name", DT.topics[1]))
)
