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

# When a `worker.process` subscriber raises before `#eofed` on an LRJ topic, `#eofed` does not run, but
# the partition should be resumed, later messages consumed and the next `#eofed` should run.

setup_karafka(allow_errors: %w[consumer.wrap.error]) do |config|
  config.kafka[:"enable.partition.eof"] = true
end

class Consumer < Karafka::BaseConsumer
  def consume
    messages.each { |message| DT[:events] << message.offset }
  end

  def eofed
    DT[:events] << :eofed
  end
end

Karafka.monitor.subscribe("worker.process") do |event|
  next unless event[:job].is_a?(Karafka::Processing::ConsumerGroups::Jobs::Eofed)
  next if DT.key?(:failed)

  DT[:failed] << true

  raise "subscriber error"
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
    eofed true
  end
end

produce(DT.topic, "1")

producer = Thread.new do
  sleep(0.1) until DT.key?(:failed)
  produce(DT.topic, "1")
end

start_karafka_and_wait_until do
  DT[:events].include?(:eofed)
end

producer.join

assert_equal [0, 1, :eofed], DT[:events]
