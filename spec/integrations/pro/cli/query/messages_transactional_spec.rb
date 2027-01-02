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

# karafka query messages on a transactional topic should return fewer messages than requested, or
# none, when the newest offsets belong to an aborted transaction or to transaction markers, while
# the watermarks show that the partition is not empty

setup_karafka

draw_topics do
  topic DT.topic do
    partitions 1
  end
end

producer = WaterDrop::Producer.new do |config|
  config.kafka = {
    "bootstrap.servers": ENV.fetch("KAFKA_BOOTSTRAP_SERVERS", "127.0.0.1:9092"),
    "transactional.id": SecureRandom.uuid
  }
end

# Offsets 0 and 1, with the commit marker at 2
producer.transaction do
  2.times { |i| producer.produce_sync(topic: DT.topic, payload: i.to_s) }
end

def query(*args)
  karafka_query("messages", "--topic_name", DT.topic, "--partition", "0", *args).first
end

def offsets(result)
  result["data"].map { |row| row["offset"] }
end

result = query("--count", "2")

assert_equal [1], offsets(result)
assert_equal [0, 3], result["meta"].values_at("low_watermark", "high_watermark")

# Offsets from 3 to 5, with the abort marker at 6
producer.transaction do
  3.times { producer.produce_sync(topic: DT.topic, payload: "aborted") }

  raise(WaterDrop::AbortTransaction)
end

producer.close

result = query("--count", "4")

assert_equal true, result["ok"]
assert_equal [], offsets(result)
assert_equal [0, 7], result["meta"].values_at("low_watermark", "high_watermark")

assert_equal [0, 1], offsets(query("--start_offset", "0"))
