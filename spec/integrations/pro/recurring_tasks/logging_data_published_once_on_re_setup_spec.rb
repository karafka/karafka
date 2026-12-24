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

# A second Karafka setup must not subscribe a second recurring-tasks logging listener, or
# every task run is written to the logs topic twice.

setup_karafka(
  allow_errors: %w[recurring_tasks.task.execute.error],
  duplications_detection: false
)

# Run the setup a second time, the way an app that re-runs setup (e.g. a Rails reload) does.
Karafka::App.setup

class CountConsumer < Karafka::BaseConsumer
  def consume
    messages.each do |message|
      DT[:messages] << message.payload
    end
  end
end

draw_routes do
  recurring_tasks(true) do
    max_wait_time 500
  end

  topic Karafka::App.config.recurring_tasks.topics.logs.name do
    consumer CountConsumer
    deserializer Karafka::App.config.recurring_tasks.deserializer
  end
end

Karafka::Pro::RecurringTasks.define("1.0.0") do
  schedule(id: "ok", cron: "0 12 31 12 *", enabled: false) do
    DT[:ok] = true
  end

  schedule(id: "err", cron: "0 12 31 12 *", enabled: false) do
    DT[:err] = true

    raise
  end
end

start_karafka_and_wait_until do
  unless @dispatched
    Karafka::Pro::RecurringTasks.trigger("*")
    @dispatched = true
  end

  ids = DT[:messages].map { |payload| payload[:task][:id] }
  done = ids.include?("ok") && ids.include?("err")

  # Wait until both tasks have logged and the logs topic stops receiving new records. The settle
  # gives a duplicate from a double-subscribed listener time to arrive, so the counts below are
  # final and this reproduces deterministically.
  size = DT[:messages].size
  @stable = (done && size == @previous) ? @stable.to_i + 1 : 0
  @previous = size

  done && @stable >= 5
end

ids = DT[:messages].map { |payload| payload[:task][:id] }

# Each task run must reach the logs topic exactly once, not once per subscribed listener.
assert_equal 1, ids.count("ok")
assert_equal 1, ids.count("err")
