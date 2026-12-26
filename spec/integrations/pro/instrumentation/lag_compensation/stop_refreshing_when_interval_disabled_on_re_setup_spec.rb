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

# A later setup that disables lag compensation must unsubscribe the refresher an earlier
# setup subscribed. If it stayed subscribed, the kept refresher would read the 0 interval on
# its first use and query Kafka for the end offsets of the long-paused partitions on every
# single events poll.

setup_karafka do |config|
  config.max_messages = 1
  config.internal.statistics.consumer_groups.lag_compensation.interval = 2_000
  config.internal.statistics.consumer_groups.lag_compensation.pause_age = 5_000
end

# Run the setup a second time with the feature off, the way an app that calls setup more
# than once does.
Karafka::App.setup do |config|
  config.internal.statistics.consumer_groups.lag_compensation.interval = 0
end

# The lag-compensation fetcher is the only caller of this method on the connection client, so
# each entry is one completed end-offsets refresh.
module OffsetQueryCounter
  def read_partition_offsets(topic_partition_offsets)
    super.tap { DT[:offset_queries] << 1 }
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(OffsetQueryCounter)

class Consumer < Karafka::BaseConsumer
  def consume
    mark_as_consumed!(messages.last)

    return if DT.key?(:paused)

    # Pause effectively forever so the partition qualifies for compensation and stays in it
    pause(messages.last.offset, 1_000_000)
    DT[:paused_at] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    DT[:paused] = true
  end
end

draw_routes(Consumer)

produce_many(DT.topic, DT.uuids(1))

start_karafka_and_wait_until do
  DT.key?(:paused) && Process.clock_gettime(Process::CLOCK_MONOTONIC) - DT[:paused_at] > 8
end

# Well past the pause age and past several refresh intervals of the first setup: with the
# refresher still subscribed this would have queried Kafka on every events poll.
assert_equal 0, DT[:offset_queries].size
