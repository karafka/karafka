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

# A pattern using `{,3}` on the `consumer` (KIP-848) protocol should be reported at boot with a
# warning naming a safe form, and the process should still start and consume the way it did
# before the report.

strio = StringIO.new

setup_karafka(consumer_group_protocol: true) do |config|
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

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error]
end

# The second part of the pattern is a topic every engine matches the way Ruby does, so the
# subscription has something to match. The `{,3}` part is what we report: RE2/J reads it as text.
matched = "#{DT.topics[1]}-match"

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(matched, 1, 1)
produce_many(DT.topics[0], DT.uuids(1))
produce_many(matched, DT.uuids(1))

draw_routes(create_topics: false) do
  topic DT.topics[0] do
    consumer Consumer
  end

  pattern(/#{DT.topics[1]}[0-9]{,3}|#{matched}/) do
    consumer Consumer
  end
end

start_karafka_and_wait_until do
  DT[:consumed].uniq.size >= 2 && DT[:reports].any?
end

assert_equal [[:consumer, [{ syntax: "{,3}", suggestion: "{0,3}" }]]], DT[:reports].uniq
assert_equal [DT.topics[0], matched].sort, DT[:consumed].uniq.sort
assert DT[:errors].empty?, DT[:errors]
assert strio.string.include?("may be read differently by RE2/J on the broker: {,3} (use {0,3})")
