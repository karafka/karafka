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

# Same as the OSS code-reload spec but on a Virtual Partitions topic. Virtual partitions run
# concurrent jobs per partition, so the constant swap runs under a lock and only once. Each
# virtual partition gets its own consumer instance and must rebuild to the reloaded class with
# the VP strategy included, consume its share of the batch once, and commit the batch offset.

# Stands in for the Rails code reloader: once the main thread flags a consumer code change,
# the next wrap swaps the Consumer constant for its reloaded version, the way Zeitwerk does.
# Virtual partition jobs wrap concurrently, so the swap runs under a lock and only once.
class Reloader
  MUTEX = Mutex.new

  def self.wrap
    MUTEX.synchronize do
      unless DT[:changed].empty? || DT[:swapped].size == 1
        DT[:swapped] << true
        Object.class_eval { remove_const(:Consumer) }
        Object.const_set(:Consumer, ConsumerReloaded)
      end
    end

    yield
  end
end

setup_karafka do |config|
  config.consumer_persistence = false
  config.internal.processing.worker_job_call_wrapper = Reloader
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:versions] << 1
  end
end

# Version of the Consumer class that the reloader swaps in
class ConsumerReloaded < Karafka::BaseConsumer
  def consume
    DT[:versions] << 2
    DT[:strategy] << singleton_class.include?(
      Karafka::Pro::Processing::ConsumerGroups::Strategies::Vp::Default
    )
    messages.each { |message| DT[:consumed] << message.offset }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    virtual_partitions(
      partitioner: ->(message) { message.offset % 2 }
    )
  end
end

produce(DT.topic, "1")

start_karafka_and_wait_until do
  if DT[:changed].empty? && DT[:versions].size == 1
    DT[:changed] << 1
    produce_many(DT.topic, DT.uuids(4))
  end

  DT[:consumed].size >= 4
end

assert_equal 1, DT[:versions].first
assert_equal [2], DT[:versions][1..].uniq
assert_equal DT[:versions].count(2), DT[:strategy].size
assert DT[:strategy].all?(true)
assert_equal [1, 2, 3, 4], DT[:consumed].sort
assert_equal 5, fetch_next_offset
