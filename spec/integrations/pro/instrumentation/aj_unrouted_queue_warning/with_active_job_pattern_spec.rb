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

# Karafka should not warn about jobs enqueued to queues that an active_job_pattern matches, and
# should warn about queues that no pattern matches

setup_karafka
setup_active_job

draw_routes(create_topics: false) do
  active_job_pattern(/#{DT.topics[0]}/)
end

Karafka::Admin.create_topic(DT.topics[0], 1, 1)
Karafka::Admin.create_topic(DT.topics[1], 1, 1)

Karafka.monitor.subscribe("active_job.queue.unrouted") do |event|
  DT[:unrouted] << event
end

class PatternJob < ActiveJob::Base
  queue_as DT.topics[0]

  karafka_options(dispatch_method: :produce_sync)

  def perform
  end
end

class UnroutedJob < ActiveJob::Base
  queue_as DT.topics[1]

  karafka_options(dispatch_method: :produce_sync)

  def perform
  end
end

PatternJob.perform_later
UnroutedJob.perform_later

assert_equal [DT.topics[1]], DT[:unrouted].map { |event| event[:queue_name] }
