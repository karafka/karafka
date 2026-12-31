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

# A throttled partition never resumes earlier than a twentieth of the interval after the last
# filtering run. The window here holds one-message batches about 0.3s apart: once the oldest
# ages out, the next entries free slots one by one, but each wake-up makes librdkafka fetch the
# partition again, so the pauses settle at the minimum, not at the gaps between entries.

setup_karafka do |config|
  config.max_messages = 1
end

Karafka.monitor.subscribe("filtering.throttled") do |event|
  DT[:timeouts] << event[:timeout]
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:consumed] << message.offset
      # Spread the batches that fill the window so their entries age out one by one
      sleep(0.3) if message.offset < 10
    end
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    throttle(limit: 10, interval: 20_000)
  end
end

produce_many(DT.topic, DT.uuids(50))

start_karafka_and_wait_until do
  DT[:timeouts].size >= 4
end

assert_equal (0...DT[:consumed].size).to_a, DT[:consumed]
# The first pause waits for the oldest batch (~17s); the later ones wait for the minimum (1s)
assert DT[:timeouts].min >= 500, "pauses shorter than the minimum: #{DT[:timeouts]}"
assert DT[:timeouts].min <= 1_000, "no pause at the minimum: #{DT[:timeouts]}"
