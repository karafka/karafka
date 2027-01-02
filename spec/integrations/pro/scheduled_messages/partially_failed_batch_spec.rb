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

# One undeliverable schedule must not starve or duplicate the others in the same dispatch. The
# oversized target fails every tick with a per-message rejection. The good targets go to another
# topic (the broker applies max.message.bytes to the whole record batch, so a good message
# sharing the partition could fail with the oversized one). With one schedule per flush chunk,
# the failing chunk must not stop the later chunks of the same tick, and its retries must not
# re-dispatch the confirmed ones.

setup_karafka(allow_errors: %w[consumer.consume.error consumer.tick.error]) { |config| config.scheduled_messages.group_id = "#{DT.group}-sched" }

# One scheduled message per flush chunk (target + tombstone), so the oversized one sits in a
# chunk of its own ahead of the good ones
Karafka::App.config.scheduled_messages.flush_batch_size = 2

class TrackConsumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:keys] << message.key }
  end
end

draw_routes do
  scheduled_messages(DT.topics[0])

  topic DT.topics[1] do
    active(false)
    config(partitions: 1, "max.message.bytes": "1000")
  end

  topic DT.topics[2] do
    consumer TrackConsumer
  end
end

Karafka.producer.monitor.subscribe("error.occurred") do |event|
  DT[:produce_errors] << event[:type] if event[:type] == "messages.produce_many_sync"
end

proxies = [
  { topic: DT.topics[1], key: "big", payload: "b" * 5_000 },
  { topic: DT.topics[2], key: "good1", payload: "good1" },
  { topic: DT.topics[2], key: "good2", payload: "good2" }
].map do |message|
  Karafka::Pro::ScheduledMessages.schedule(
    message: message,
    # All due at once, the oversized one first, so it fails in the first chunk of the tick
    epoch: Time.now.to_i,
    envelope: { topic: DT.topics[0], partition: 0 }
  )
end

Karafka.producer.produce_many_sync(proxies)

late = Karafka::Pro::ScheduledMessages.schedule(
  message: { topic: DT.topics[2], key: "late", payload: "late" },
  epoch: Time.now.to_i,
  envelope: { topic: DT.topics[0], partition: 0 }
)

start_karafka_and_wait_until(sleep: 1) do
  # Let the oversized target fail at least twice, so its retries are proven not to duplicate
  # or starve the good ones, then schedule one more message while it keeps failing
  if DT[:produce_errors].size >= 2 && DT[:keys].uniq.size >= 2 && !DT.key?(:late_sent)
    DT[:late_sent] = true
    Karafka.producer.produce_many_sync([late])
  end

  DT[:keys].uniq.size >= 3
end

# Every good schedule delivered exactly once, including the one scheduled while the oversized
# one was already failing
assert_equal %w[good1 good2 late], DT[:keys].sort
assert_equal 0, Karafka::Admin.read_topic(DT.topics[1], 0, 10).size
