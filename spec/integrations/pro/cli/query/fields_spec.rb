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

# karafka query --fields should return only the requested fields, including nested ones, so long
# lists like topic configs can be cut down, and reject fields the action does not return, also when
# there are no rows

setup_karafka

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

def query(*args)
  karafka_query(*args).first
end

result = query("topic", "--topic_name", DT.topic, "--fields", "topic_name,partitions.partition")

assert_equal true, result["ok"]
assert_equal(
  { "topic_name" => DT.topic, "partitions" => [{ "partition" => 0 }, { "partition" => 1 }] },
  result["data"]
)

configs = query("topic", "--topic_name", DT.topic, "--fields", "configs.name,configs.value")
configs = configs["data"]["configs"]

assert_equal %w[configs], query("topic", "--topic_name", DT.topic, "--fields", "configs")["data"].keys
assert configs.size > 1
assert_equal [%w[name value]], configs.map(&:keys).uniq

topics = query("topics", "--pattern", "^#{DT.topic}$", "--fields", "topic_name")

assert_equal [{ "topic_name" => DT.topic }], topics["data"]

result, status = karafka_query("topics", "--pattern", "^#{DT.topic}-missing$", "--fields", "topic")

assert_equal 2, status
assert_equal "invalid_args", result["error"]
assert_equal(
  { "fields" => "must be one or more of: topic_name, partition_count" },
  result["details"]["errors"]
)
