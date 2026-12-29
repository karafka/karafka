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

# A user subscriber registered before the setup (e.g. in a Rails initializer) that raises on
# `rebalance.partitions_revoked` must not make the performance tracker keep the measurements of a
# partition this process no longer has.

Karafka::App.monitor.subscribe("rebalance.partitions_revoked") do
  DT[:raises] << true
  raise StandardError, "raising revoked subscriber"
end

setup_karafka(allow_errors: %w[callbacks.rebalance.partitions_revoked.error])

class Consumer < Karafka::BaseConsumer
  def consume
    DT[:subscription_group_id] = topic.subscription_group.id
    sleep(0.02)
  end
end

draw_routes(Consumer)

produce(DT.topic, DT.uuid)

tracker = Karafka::Pro::Instrumentation::PerformanceTracker.instance

start_karafka_and_wait_until do
  next false unless DT.key?(:subscription_group_id)

  DT[:p95] = tracker.processing_time_p95(DT[:subscription_group_id], DT.topic, 0)
  DT[:p95].positive?
end

assert !DT[:raises].empty?
assert_equal 0, tracker.processing_time_p95(DT[:subscription_group_id], DT.topic, 0)
