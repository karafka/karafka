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

# When the transaction block fails, the piped batch and the offset marking have to be aborted
# together. A read_committed reader has to see only the control messages committed earlier
# and the offset is not committed.

setup_karafka do |config|
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.max_messages = 10
end

class PipeAbortError < StandardError; end

class Consumer < Karafka::BaseConsumer
  def consume
    return if DT.key?(:errored)
    # A cold assignment poll can deliver a single message. Skip it so the aborted
    # dispatch is always a batch
    return if messages.size < 2

    begin
      transaction do
        DT[:calls] << pipe_many_async(topic: DT.topics[1], messages: messages).size
        DT[:marked] << mark_as_consumed(messages.last)

        raise(PipeAbortError, "Expected failure to abort the pipe transaction")
      end
    rescue PipeAbortError
      DT[:errored] = true
    end
  end
end

draw_topics do
  topic DT.topics[1] do
    partitions 1
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    manual_offset_management true
  end
end

PAYLOADS = DT.uuids(10)
CONTROL = DT.uuids(3)

produce_many(DT.topic, PAYLOADS)
# Positive control: committed before the abort, so a read_committed reader has to see it
produce_many(DT.topics[1], CONTROL)

start_karafka_and_wait_until do
  DT.key?(:errored)
end

# Exactly one call piped a multi-message batch and the marking succeeded before the abort
assert_equal 1, DT[:calls].size
assert DT[:calls].first > 1
assert_equal [true], DT[:marked]

committed = Karafka::Admin
  .new(kafka: { "isolation.level": "read_committed" })
  .read_topic(DT.topics[1], 0, 100, 0)

assert_equal CONTROL, committed.map(&:raw_payload)

# The marking rolled back with the transaction
assert_equal 0, fetch_next_offset
