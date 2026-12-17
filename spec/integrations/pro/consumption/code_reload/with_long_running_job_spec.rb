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

# Same as the OSS code-reload spec but on a Long Running Jobs topic. The LRJ pause is
# registered by the old instance before the swap, so the rebuilt instance must carry the LRJ
# strategy and be able to mark offsets and resume the partition.

# Stands in for the Rails code reloader: once the main thread flags a consumer code change,
# the next wrap swaps the Consumer constant for its reloaded version, the way Zeitwerk does.
class Reloader
  def self.wrap
    if DT[:changed].size == 1 && DT[:swapped].empty?
      DT[:swapped] << true
      Object.class_eval { remove_const(:Consumer) }
      Object.const_set(:Consumer, ConsumerReloaded)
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
      Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default
    )
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
  end
end

produce(DT.topic, "1")

start_karafka_and_wait_until do
  if DT[:changed].empty? && DT[:versions].size == 1
    DT[:changed] << 1
    produce(DT.topic, "2")
  end

  DT[:versions].size >= 2
end

assert_equal [1, 2], DT[:versions]
assert_equal [true], DT[:strategy]
assert_equal 2, fetch_next_offset
