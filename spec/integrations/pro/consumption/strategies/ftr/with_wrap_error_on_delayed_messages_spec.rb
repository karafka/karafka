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

# When `#wrap` raises for `#consume` of messages that `delay_by` held back, they should be retried
# and not skipped

setup_karafka(allow_errors: %w[consumer.wrap.error])

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:consumed] << message.offset }
  end

  def wrap(action)
    if action == :consume && DT[:failed].size < 2
      DT[:failed] << messages.first.offset

      raise "no producer in the pool"
    end

    yield
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    delay_by(2_000)
  end
end

produce_many(DT.topic, DT.uuids(3))

started_at = Time.now

start_karafka_and_wait_until do
  if DT[:failed].any? && !DT.key?(:second)
    DT[:second] = true
    produce_many(DT.topic, DT.uuids(3))
  end

  DT[:consumed].uniq.size >= 6 || Time.now - started_at > 30
end

assert_equal [0, 0], DT[:failed]
assert_equal [0, 1, 2, 3, 4, 5], DT[:consumed]
assert_equal 6, fetch_next_offset
