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

# When the automatic marking after a batch fails with a transactional producer and we still own the
# partition, the batch should be consumed again instead of moving on without its offset

TRANSACTIONAL_ID = SecureRandom.uuid

setup_karafka(allow_errors: %w[consumer.after_consume.error]) do |config|
  config.kafka[:"transactional.id"] = TRANSACTIONAL_ID
  config.max_messages = 5
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << event[:error].code
end

# Takes over the transactional id, so the default producer can no longer commit
def fence_default_producer
  producer = WaterDrop::Producer.new do |config|
    config.kafka = {
      "bootstrap.servers": Karafka::App.config.kafka[:"bootstrap.servers"],
      "transactional.id": TRANSACTIONAL_ID
    }
  end

  producer.transaction { nil }
  producer.close
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:first_offsets] << messages.first.offset

    # The first batch is marked, so there is a committed offset to stay on
    fence_default_producer if DT[:first_offsets].size == 2
  end
end

draw_topics do
  topic DT.topic do
    partitions 2
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
  end
end

produce_many(DT.topic, DT.uuids(50), partition: 1)

start_karafka_and_wait_until do
  DT[:first_offsets].size >= 5
end

first, *retried = DT[:first_offsets]
committed = Karafka::Admin.read_lags_with_offsets.fetch(DT.group).fetch(DT.topic).fetch(1).fetch(:offset)

assert_equal 0, first
assert committed.positive?
assert_equal [committed], retried.uniq
assert_equal [:fenced], DT[:errors].uniq
