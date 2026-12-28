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

# We should be able to pipe a whole batch and mark as consumed within one transaction.
# On success the messages become visible and the offset is committed together with them.

setup_karafka do |config|
  config.kafka[:"transactional.id"] = SecureRandom.uuid
  config.max_messages = 10
end

class Consumer1 < Karafka::BaseConsumer
  def consume
    transaction do
      DT[:calls] << messages.size
      pipe_many_async(topic: DT.topics[1], messages: messages)
      mark_as_consumed(messages.last)
    end
  end
end

class Consumer2 < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:piped] << message
    end
  end
end

draw_topics do
  topic DT.topics[1] do
    partitions 1
  end
end

draw_routes do
  consumer_group DT.group do
    topic DT.topics[0] do
      consumer Consumer1
      manual_offset_management true
    end
  end

  topic DT.topics[1] do
    consumer Consumer2
  end
end

PAYLOADS = DT.uuids(10)

produce_many(DT.topic, PAYLOADS)

start_karafka_and_wait_until do
  DT[:piped].size >= 10
end

assert_equal 10, DT[:piped].size
# At least one call has to pipe more than one message, otherwise the batch path was not used
assert DT[:calls].max > 1
assert_equal PAYLOADS, DT[:piped].map(&:raw_payload)
assert_equal (0..9).to_a, DT[:piped].map { |message| message.headers["source_offset"].to_i }
# The transaction commits the offset together with the piped messages
assert_equal 10, fetch_next_offset
