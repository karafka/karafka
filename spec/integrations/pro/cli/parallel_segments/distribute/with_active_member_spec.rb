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

# Karafka parallel segments distribute should print a readable failure and exit with 1 when a
# parallel segments consumer group has active members, because Kafka accepts offsets changes
# only for empty consumer groups

setup_karafka

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:offsets] << message.offset }

    mark_as_consumed!(messages.last)
  end
end

draw_routes do
  consumer_group DT.group do
    parallel_segments(
      count: 2,
      partitioner: ->(msg) { msg.key }
    )
    topic DT.topic do
      consumer Consumer
    end
  end
end

produce_many(DT.topic, DT.uuids(10))

# Offsets of the segment origin so that distribute has something to apply
Karafka::Admin.seek_consumer_group(DT.group, { DT.topic => { 0 => 5, 1 => 5 } })

ARGV[0] = "parallel_segments"
ARGV[1] = "distribute"
ARGV[2] = "--force"

results = nil

# The server runs in the parallel segments consumer groups, so they have active members.
# The command has to run while the server is still active, so it runs from the watcher thread
start_karafka_and_wait_until do
  next false unless DT[:offsets].size >= 10

  DT[:status] = nil

  results = capture_stdout do
    Karafka::Cli.start
  rescue SystemExit => e
    DT[:status] = e.status
  end

  true
end

assert_equal 1, DT[:status]
assert results.include?("Adjusting offsets of parallel segments consumer group")
assert results.include?("has active members. Stop them and try again")
