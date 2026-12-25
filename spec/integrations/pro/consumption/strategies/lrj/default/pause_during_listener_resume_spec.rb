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

# When an LRJ consumer pauses while the listener is already resuming the expired previous pause, the
# client resume must not undo the new client pause. Otherwise the user pause is lost and the message
# is consumed again right away.
# A slow client resume makes the race window wider.

setup_karafka

module SlowResume
  def resume(*)
    if DT.key?(:expired) && !DT.key?(:resuming)
      DT[:resuming] = true

      sleep(1)
    end

    super
  end
end

Karafka::Connection::ConsumerGroups::Client.prepend(SlowResume)

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:times] << Process.clock_gettime(Process::CLOCK_MONOTONIC)

    return if DT[:times].size > 1

    DT[:expired] = true
    resume
    sleep(0.05) until DT.key?(:resuming)
    pause(messages.first.offset, 5_000)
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
  DT[:times].size >= 2
end

assert DT[:times][1] - DT[:times][0] >= 4.5
