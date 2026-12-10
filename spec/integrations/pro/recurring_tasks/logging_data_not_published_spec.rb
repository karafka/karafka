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

# When `recurring_tasks.logging` is set to false, tasks should still run but no execution
# data should be published to the logs topic

setup_karafka(allow_errors: %w[recurring_tasks.task.execute.error]) do |config|
  config.recurring_tasks.logging = false
end

Karafka.monitor.subscribe("recurring_tasks.task.executed") do |event|
  DT[:executed] << event[:task].id
end

Karafka.monitor.subscribe("error.occurred") do |event|
  next unless event[:type] == "recurring_tasks.task.execute.error"

  DT[:errors] << event[:task].id
end

draw_routes do
  recurring_tasks(true) do
    max_wait_time 500
  end
end

Karafka::Pro::RecurringTasks.define("1.0.0") do
  schedule(id: "a", cron: "0 12 31 12 *", enabled: false) do
    DT[:a] = true
  end

  schedule(id: "b", cron: "0 12 31 12 *", enabled: false) do
    DT[:b] = true

    raise
  end
end

start_karafka_and_wait_until do
  unless @dispatched
    Karafka::Pro::RecurringTasks.trigger("*")
    @dispatched = true
  end

  DT[:executed].include?("a") && DT[:errors].include?("b")
end

assert_equal %w[a], DT[:executed].to_a
assert_equal %w[b], DT[:errors].to_a

assert DT[:a]
assert DT[:b]

logs = Karafka::Admin.read_topic(
  Karafka::App.config.recurring_tasks.topics.logs.name,
  0,
  10
)

assert_equal [], logs
