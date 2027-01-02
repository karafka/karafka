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

# When a partition is revoked and assigned back to the same process while its `#eofed` still runs,
# the new consumer instance should start to work only after this `#eofed` is done.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 5
  config.shutdown_timeout = 60_000
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << [partition, object_id, monotonic_now]
  end

  def eofed
    first = DT[:started].none? { |started, _| started == partition }
    started_at = monotonic_now
    DT[:started] << [partition, object_id]
    sleep(15) if first
    DT[:eofed] << [partition, object_id, started_at, monotonic_now]
  end

  def revoked
    DT[:revoked] << [partition, object_id, monotonic_now]
  end

  private

  def monotonic_now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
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
    long_running_job true
    eofed true
  end
end

2.times { |partition| produce(DT.topic, "1", partition: partition) }

consumer = setup_rdkafka_consumer

other = Thread.new do
  sleep(0.1) until DT[:started].map(&:first).uniq.size >= 2

  consumer.subscribe(DT.topic)

  until DT[:stop].any?
    message = consumer.poll(100)

    DT[:jumped] << message.partition if message
    # Data that the reclaimed partition should not get until the old `#eofed` is done
    next if DT[:revoked].size < 2 || DT[:produced].any?

    DT[:produced] << true
    2.times { |partition| produce(DT.topic, "1", partition: partition) }
  end

  consumer.close
end

def kept_partition
  DT[:jumped].first.zero? ? 1 : 0
end

start_karafka_and_wait_until do
  DT[:jumped].any? && DT[:consumed].count { |partition, _, _| partition == kept_partition } >= 2
end

DT[:stop] << true
other.join

_, old_id, _, finished_at = DT[:eofed].find { |partition, *| partition == kept_partition }
_, _, revoked_at = DT[:revoked].find { |partition, *| partition == kept_partition }
_, new_id, consumed_at = DT[:consumed].select { |partition, *| partition == kept_partition }[1]

assert_not_equal old_id, new_id
assert revoked_at < finished_at
assert consumed_at > finished_at
