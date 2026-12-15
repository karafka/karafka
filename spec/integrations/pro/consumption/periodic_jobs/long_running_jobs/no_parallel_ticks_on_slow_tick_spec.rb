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

# When running on LRJ, a tick that runs longer than the periodic interval should not get another
# tick of the same partition started in parallel

setup_karafka

MUTEX = Mutex.new
DT[:running] = 0
DT[:max] = 0

class Consumer < Karafka::BaseConsumer
  def consume
  end

  def tick
    MUTEX.synchronize do
      DT[:running] += 1
      DT[:max] = [DT[:max], DT[:running]].max
    end

    sleep(3)
    DT[:ticks] << true

    MUTEX.synchronize { DT[:running] -= 1 }
  end
end

draw_routes do
  topic DT.topic do
    consumer Consumer
    periodic(interval: 1_000)
    long_running_job true
  end
end

start_karafka_and_wait_until do
  DT[:ticks].size >= 3
end

assert_equal 1, DT[:max]
