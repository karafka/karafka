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

# Same as the OSS broken-reloaded-class spec but on a Long Running Jobs topic. LRJ schedules
# a never-ending pause before the batch, lifted only by the after-consume flow. A failed
# consumer class rebuild must engage that flow, so the never-ending pause gets replaced by
# the retry pause, the batch is retried and after the class is fixed it runs on the reloaded
# class without losing any offset.

# Stands in for the Rails code reloader: once the main thread flags a consumer code change,
# the next wrap swaps the Consumer constant for a broken version, the way reloading a
# consumer file with a syntax error leaves the class unloadable.
class Reloader
  def self.wrap
    if DT[:changed].size == 1 && DT[:swapped].empty?
      DT[:swapped] << true
      Object.class_eval { remove_const(:Consumer) }
      Object.const_set(:Consumer, ConsumerBroken)
    end

    yield
  end
end

# Stands in for a consumer file that does not load: the constant resolves but building an
# instance raises, the way a SyntaxError raised while the autoloader loads the file would
class ConsumerBroken < Karafka::BaseConsumer
  def self.new(*)
    raise SyntaxError, "syntax error in the reloaded consumer file"
  end
end

# Version of the Consumer class that the reloader swaps in once the broken one is fixed
class ConsumerReloaded < Karafka::BaseConsumer
  def consume
    DT[:versions] << 2
    DT[:offsets] << messages.map(&:offset)
  end
end

setup_karafka(allow_errors: true) do |config|
  config.consumer_persistence = false
  config.internal.processing.worker_job_call_wrapper = Reloader
  config.pause.timeout = 100
  config.pause.max_timeout = 100
end

Karafka.monitor.subscribe("error.occurred") do |event|
  DT[:errors] << [event[:type], event[:error].class.to_s]
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:versions] << 1
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    long_running_job true
  end
end

produce(DT.topic, "0")

start_karafka_and_wait_until do
  if DT[:changed].empty? && DT[:versions].size == 1
    DT[:changed] << 1
    produce(DT.topic, "1")
  end

  # Once the consumption error is recorded, fix the class the way a developer fixing the
  # consumer file would
  if DT[:errors].any? { |type, _| type == "consumer.consume.error" } && DT[:fixed].empty?
    DT[:fixed] << true
    Object.class_eval { remove_const(:Consumer) }
    Object.const_set(:Consumer, ConsumerReloaded)
  end

  DT[:offsets].size == 1 && sleep(1) || false
end

assert_equal [1, 2], DT[:versions]
assert_equal [[1]], DT[:offsets]
# The rebuild failure was contained and reported as a consumption error, not a worker crash
assert(DT[:errors].include?(["consumer.consume.error", "SyntaxError"]))
assert_equal 2, fetch_next_offset
