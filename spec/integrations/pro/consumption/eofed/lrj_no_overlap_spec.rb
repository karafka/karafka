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

# On LRJ topics `#eofed` does not block polling. New data that arrives while it runs should wait
# until it is done, without any `#consume` or another `#eofed` of this partition next to it.

setup_karafka do |config|
  config.kafka[:"enable.partition.eof"] = true
  config.concurrency = 5
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:consumed] << [partition, monotonic_now]

    messages.each { |message| DT[:offsets] << [partition, message.offset] }
  end

  def eofed
    started_at = monotonic_now
    DT[:started] << partition
    sleep(2)
    DT[:eofed] << [partition, started_at, monotonic_now]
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

2.times { |partition| produce_many(DT.topic, DT.uuids(2), partition: partition) }

# Without the pause these messages would be consumed while the first `#eofed` still runs
producer = Thread.new do
  sleep(0.1) until DT[:started].uniq.size >= 2

  5.times do
    2.times { |partition| produce(DT.topic, "1", partition: partition) }
    sleep(0.2)
  end
end

start_karafka_and_wait_until do
  DT[:offsets].size >= 14 && DT[:eofed].map(&:first).tally.values_at(0, 1).all? { |count| count.to_i >= 2 }
end

producer.join

consumed_during_eofed = DT[:consumed].count do |partition, at|
  DT[:eofed].any? { |eofed, from, to| eofed == partition && at > from && at < to }
end

overlapping_eofed = DT[:eofed].combination(2).count do |(partition1, from1, to1), (partition2, from2, to2)|
  partition1 == partition2 && from1 < to2 && from2 < to1
end

assert_equal 0, consumed_during_eofed
assert_equal 0, overlapping_eofed

2.times do |partition|
  offsets = DT[:offsets].select { |consumed, _| consumed == partition }.map(&:last)

  assert_equal (0..6).to_a, offsets
end
