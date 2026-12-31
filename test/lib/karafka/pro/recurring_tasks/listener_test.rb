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

describe_current do
  let(:log_calls) { [] }

  let(:listener) { described_class.new }

  let(:event) { stub.responds_like_instance_of(Karafka::Core::Monitoring::Event) }
  let(:dispatcher) { Karafka::Pro::RecurringTasks::Dispatcher }

  describe "#on_recurring_tasks_task_executed" do
    before { dispatcher.stubs(:log).with { |*args| log_calls << args } }

    it "logs the event using Dispatcher" do
      listener.on_recurring_tasks_task_executed(event)

      assert_equal [[event]], log_calls
    end
  end

  describe "#on_error_occurred" do
    before { dispatcher.stubs(:log).with { |*args| log_calls << args } }

    context "when event type is recurring_tasks.task.execute.error" do
      let(:event) { { type: "recurring_tasks.task.execute.error", other_data: "data" } }

      it "logs the event using Dispatcher" do
        listener.on_error_occurred(event)

        assert_equal [[event]], log_calls
      end
    end

    context "when event type is not recurring_tasks.task.execute.error" do
      let(:event) { { type: "some_other_error", other_data: "data" } }

      it "does not log the event" do
        listener.on_error_occurred(event)

        assert_equal [], log_calls
      end
    end
  end
end
