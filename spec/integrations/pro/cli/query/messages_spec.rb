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

# karafka query messages should print a bounded number of raw messages of a partition (the newest
# ones unless an offset is given, always oldest first) with the partition watermarks, with payloads
# cut to the requested size, big keys and headers cut and binary data in Base64 with its encoding,
# and should not create a topic it was asked about

setup_karafka

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

produce(DT.topic, "first", key: "/wA=", headers: { "h" => "v" }, partition: 1)
produce(DT.topic, "second", partition: 1)
produce(DT.topic, "third", partition: 1)
produce(DT.topic, "\xFF\x00".b, partition: 1)

def query(*args)
  karafka_query("messages", "--topic_name", *args)
end

result, status = query(DT.topic, "--partition", "1", "--count", "2")

assert_equal 0, status
assert_equal true, result["ok"]
assert_equal [0, 4], result["meta"].values_at("low_watermark", "high_watermark")
# The newest messages, oldest first
assert_equal [2, 3], result["data"].map { |row| row["offset"] }
assert_equal ["third", "/wA="], result["data"].map { |row| row["payload"] }
assert_equal %w[utf8 base64], result["data"].map { |row| row["payload_encoding"] }

result, = query(DT.topic, "--partition", "1", "--start_offset", "0", "--count", "1")
first = result["data"].first

assert_equal(
  [1, 0, "/wA=", "utf8", "first", 5, false, false],
  first.values_at(
    "partition", "offset", "key", "key_encoding", "payload", "payload_size",
    "payload_truncated", "headers_truncated"
  )
)
assert_equal(
  [
    {
      "name" => "h",
      "name_encoding" => "utf8",
      "name_truncated" => false,
      "value" => "v",
      "value_encoding" => "utf8",
      "value_truncated" => false
    }
  ],
  first["headers"]
)
assert_equal true, first["timestamp"].match?(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/)

result, = query(DT.topic, "--partition", "1", "--start_offset", "1", "--count", "1", "--max_payload_size", "3")

assert_equal ["sec", 6, true], result["data"].first.values_at("payload", "payload_size", "payload_truncated")

# An empty partition
result, = query(DT.topic, "--partition", "0")

assert_equal [], result["data"]
assert_equal [0, 0], result["meta"].values_at("low_watermark", "high_watermark")

# A start offset after the newest message
result, status = query(DT.topic, "--partition", "1", "--start_offset", "10")

assert_equal 0, status
assert_equal [], result["data"]
assert_equal [0, 4], result["meta"].values_at("low_watermark", "high_watermark")

produce(
  DT.topic,
  "big",
  key: "k" * 1_001,
  headers: { "n" * 1_001 => "v" * 1_001, "many" => Array.new(100, "v") },
  partition: 0
)

result, = query(DT.topic, "--partition", "0")
big = result["data"].first

assert_equal ["k" * 1_000, true], big.values_at("key", "key_truncated")
assert_equal(
  ["n" * 1_000, true, "v" * 1_000, true],
  big["headers"].first.values_at("name", "name_truncated", "value", "value_truncated")
)
assert_equal [100, true], [big["headers"].size, big["headers_truncated"]]

# A header name that is not valid UTF-8 does not hide the messages
produce(DT.topic, "named", headers: { "\xFFh".b => "v" }, partition: 0)

result, status = query(DT.topic, "--partition", "0")

assert_equal 0, status
assert_equal %w[big named], result["data"].map { |row| row["payload"] }
assert_equal %w[/2g= base64], result["data"].last["headers"].first.values_at("name", "name_encoding")

result, status = query(DT.topic, "--partition", "1", "--count", "101")

assert_equal 2, status
assert_equal "invalid_args", result["error"]
assert_equal ["count"], result["details"]["errors"].keys

result, status = query(DT.topic, "--partition", "2")

assert_equal 3, status
assert_equal "not_found", result["error"]

missing = "#{DT.topic}-missing"
result, status = query(missing, "--partition", "0")

assert_equal 3, status
assert_equal "not_found", result["error"]
assert_equal false, Karafka::Admin.cluster_info.topics.any? { |t| t[:topic_name] == missing }
