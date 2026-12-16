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

# With `fetched_partitions_only` on, the emitted statistics must not carry the `_d` / `_fd`
# keys of the topic-level `-1` partition while the fetched partitions keep their decoration.

setup_karafka do |config|
  config.internal.statistics.consumer_groups.fetched_partitions_only = true
end

draw_routes do
  topic DT.topic do
    config(partitions: 2)
    consumer Class.new(Karafka::BaseConsumer)
  end
end

Karafka::App.monitor.subscribe("statistics.emitted") do |event|
  partitions = event.payload[:statistics].dig("topics", DT.topic, "partitions")
  DT[:emits] << partitions if partitions
end

start_karafka_and_wait_until do
  DT[:emits].size >= 2
end

partitions = DT[:emits].last

assert partitions.key?("-1")
assert partitions["-1"].keys.none? { |key| key.end_with?("_d") }
assert partitions["0"].keys.any? { |key| key.end_with?("_d") }
assert partitions["1"].keys.any? { |key| key.end_with?("_d") }
