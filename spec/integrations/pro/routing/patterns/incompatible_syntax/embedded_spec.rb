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

# An embedded start never warms up, so the boot report must reach an embedded app too. This
# scenario runs Karafka with `Karafka::Embedded.start` and asserts the report arrives exactly
# once with its log line while the app consumes the way it did before the report.

strio = StringIO.new

setup_karafka do |config|
  config.logger = Logger.new(strio)
  config.kafka[:"topic.metadata.refresh.interval.ms"] = 2_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << topic.name
  end
end

Karafka.monitor.subscribe("routing.pattern.incompatible") do |event|
  DT[:reports] << [event[:protocol], event[:findings]]
end

# The second part of the pattern is a topic every engine matches the way Ruby does, so the
# subscription has something to match. The `\d` part is what we report: glibc reads it as a `d`.
matched = "#{DT.topics[1]}-match"

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(matched, 1, 1)
produce_many(DT.topics[0], DT.uuids(1))
produce_many(matched, DT.uuids(1))

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    consumer Consumer
  end

  pattern(/#{DT.topics[1]}-\d|#{matched}/) do
    consumer Consumer
  end
end

Karafka::Embedded.start

deadline = Time.now + 60

sleep(0.1) until (DT[:consumed].uniq.size >= 2 && DT[:reports].any?) || Time.now > deadline

Karafka::Embedded.stop

assert_equal [[:classic, [{ syntax: '\d', suggestion: "[0-9]" }]]], DT[:reports]
assert_equal [DT.topics[0], matched].sort, DT[:consumed].uniq.sort
assert strio.string.include?('may be read differently by the libc of this host: \d (use [0-9])')
