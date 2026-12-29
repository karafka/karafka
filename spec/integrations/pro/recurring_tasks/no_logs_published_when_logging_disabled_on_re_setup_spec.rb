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

# A later setup that disables executions logging must unsubscribe the logging listener an
# earlier setup subscribed. If it stayed subscribed, task runs would keep reaching the logs
# topic even though config.recurring_tasks.logging is false.

setup_karafka(allow_errors: %w[recurring_tasks.task.execute.error])

# Run the setup a second time with logging off, the way an app that calls setup more than
# once does.
Karafka::App.setup do |config|
  config.recurring_tasks.logging = false
end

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

  if DT.key?(:ok) && DT.key?(:err)
    @ran_at ||= Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Give any log record a few poll cycles to arrive. With the listener still subscribed,
  # both task runs would reach the logs topic well within this settle, so the assertion
  # below is final.
  @ran_at && Process.clock_gettime(Process::CLOCK_MONOTONIC) - @ran_at > 3
end

# With logging off, no task run may reach the logs topic.
assert_equal 0, DT[:messages].size
