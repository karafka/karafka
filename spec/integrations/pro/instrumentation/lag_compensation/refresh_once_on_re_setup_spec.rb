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

# A second Karafka setup must not subscribe a second lag-compensation refresher, or every
# refresh interval queries Kafka twice for the end offsets of the long-paused partitions.

setup_karafka do |config|
  config.max_messages = 1
  config.internal.statistics.consumer_groups.lag_compensation.interval = 2_000
  config.internal.statistics.consumer_groups.lag_compensation.pause_age = 5_000
end

# Run the setup a second time, the way an app that calls setup more than once does.
Karafka::App.setup

# The lag-compensation fetcher is the only caller of this method on the connection client, so
# each entry is one completed end-offsets refresh. Both refreshers react to the same poll
# event, so a double subscription queries within one dispatch.
module OffsetQueryCounter
  def read_partition_offsets(topic_partition_offsets)
    super.tap { DT[:offset_queries] << Process.clock_gettime(Process::CLOCK_MONOTONIC) }
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(OffsetQueryCounter)

class Consumer < Karafka::BaseConsumer
  def consume
    mark_as_consumed!(messages.last)

    return if DT.key?(:paused)

    # Pause effectively forever so the partition qualifies for compensation and stays in it
    pause(messages.last.offset, 1_000_000)
    DT[:paused] = true
  end
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(1))

start_karafka_and_wait_until do
  # Settle past the first refresh so a double subscription's second query lands before the
  # check, while the next interval tick is still 2 seconds away
  !DT[:offset_queries].empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) - DT[:offset_queries].last > 0.3
end

assert_equal 1, DT[:offset_queries].size
