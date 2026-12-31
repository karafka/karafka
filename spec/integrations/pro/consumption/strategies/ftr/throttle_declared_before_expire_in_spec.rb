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

# When throttle is declared before expire_in, messages dropped by the Expirer must not use the
# throttle limit, so the fresh messages reach the consumer in the first pass instead of one
# interval per five messages.

setup_karafka

Karafka.monitor.subscribe("filtering.throttled") do
  DT[:throttled] << true
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:consumed] << message.offset
    end
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    throttle(limit: 5, interval: 600_000)
    expire_in(300_000)
  end
end

old_timestamp = ((Time.now.to_f * 1_000).to_i - 600_000)

produce_many(DT.topic, DT.uuids(30), timestamp: old_timestamp)
produce_many(DT.topic, DT.uuids(5))

start_karafka_and_wait_until do
  DT[:consumed].size >= 5
end

assert_equal (30..34).to_a, DT[:consumed]
assert DT[:throttled].empty?
