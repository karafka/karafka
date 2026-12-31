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
# - Reading, referencing, and linking for personal and commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# A throttled partition must resume once the oldest batch in the window leaves it, not a full
# interval after the latest batch, but never earlier than a twentieth of the interval after the
# last filtering run. Here the first batch is well inside the window when the second one is
# refused: the oldest batch ages out long after that minimum, so it decides the pause.

setup_karafka

Karafka.monitor.subscribe("filtering.throttled") do |event|
  DT[:timeouts] << event[:timeout]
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
    throttle(limit: 5, interval: 20_000)
  end
end

produce_many(DT.topic, DT.uuids(3))

Thread.new do
  sleep(0.1) until DT[:consumed].size >= 3
  # Leave the first batch inside the window: 8s into a 20s interval, so the pause is about 12s.
  sleep(8)
  produce_many(DT.topic, DT.uuids(5))
end

start_karafka_and_wait_until do
  DT[:consumed].size >= 8
end

assert_equal (0..7).to_a, DT[:consumed]
assert DT[:timeouts].any?
# The first pause is the time left until the oldest batch ages out (~12s), not the full 20s.
assert DT[:timeouts].first <= 12_000
