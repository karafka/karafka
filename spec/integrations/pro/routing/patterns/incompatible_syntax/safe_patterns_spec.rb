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
# Patterns whose syntax every engine reads the way Ruby does must start and consume as
# before: `\w` and `[0-9]` are read the same by Ruby, by the libcs and by RE2/J, and a
# shorthand inside a trailing run of atoms that can all match nothing cannot add a topic to
# a subscription that has no end anchor anyway.

setup_karafka do |config|
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << topic.name
  end
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

matched = "#{DT.topics[1]}-match"

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(matched, 1, 1)
produce_many(DT.topics[0], DT.uuids(1))
produce_many(matched, DT.uuids(1))

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    consumer Consumer
  end

  pattern(/#{DT.topics[1]}-\w+|#{DT.topics[2]}[0-9]*|#{matched}/) do
    consumer Consumer
  end
end

start_karafka_and_wait_until do
  DT[:consumed].uniq.size >= 2
end

assert_equal [DT.topics[0], matched].sort, DT[:consumed].uniq.sort
assert DT[:errors].empty?, DT[:errors]
