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

# When Karafka forcefully terminates under Pro, the app.stopping.error event should carry a
# frozen snapshot of the jobs still in processing, not the live Hash that workers keep changing.

setup_karafka(allow_errors: true) do |config|
  config.shutdown_timeout = 1_000
  config.max_wait_time = 500
end

class Consumer < Karafka::BaseConsumer
  def consume
    DT[0] << true
    # This will "fake" a hanging job just long enough to exceed the short shutdown timeout
    sleep(5)
  end
end

draw_routes(Consumer)

produce(DT.topic, "1")

Karafka.monitor.subscribe("error.occurred") do |event|
  next unless event[:type] == "app.stopping.error"

  in_processing = event.payload[:in_processing]

  assert in_processing.is_a?(Hash), "in_processing should be a Hash"
  assert !in_processing.empty?, "Expected at least one group with in-processing jobs"
  assert in_processing.frozen?, "in_processing should be a frozen snapshot, not the live Hash"

  DT[:assertions_passed] << true
end

start_karafka_and_wait_until do
  if DT[0].empty?
    false
  else
    sleep 1
    true
  end
end

# This sleep is not a problem. Since Karafka runs in a background thread and in this scenario is
# suppose to exit with 2 from a different thread, we just block it so Karafka has time to actually
# end the process as expected
sleep
