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
  let(:snapshot_calls) { [] }
  let(:disable_calls) { [] }
  let(:call_calls) { [] }
  let(:previous_time_calls) { [] }
  let(:enable_calls) { [] }

  let(:executor) { described_class.new }

  let(:schedule) { Karafka::Pro::RecurringTasks::Schedule.new(version: "1.0.0") }
  let(:task) { Karafka::Pro::RecurringTasks::Task.new(id: "task1", cron: "* * * * *") }
  let(:dispatcher) { Karafka::Pro::RecurringTasks::Dispatcher.new }
  let(:matcher) { Karafka::Pro::RecurringTasks::Matcher.new }
  let(:command_name) { "disable" }
  let(:command_hash) { { command: { name: command_name }, task: { id: :task1 } } }
  let(:schedule_hash) do
    {
      schedule_version: "1.0.0",
      tasks: {
        task1: {
          id: :task1,
          previous_time: Time.now.to_i,
          enabled: true
        }
      }
    }
  end

  before do
    Karafka::Pro::RecurringTasks.stubs(:schedule).returns(schedule)
    schedule.stubs(:each).yields(task)
    executor.stubs(:snapshot).with { |*args| snapshot_calls << args }
    matcher.stubs(:matches?).returns(true)
    task.stubs(:call).with { |*args| call_calls << args }
    task.stubs(:disable).with { |*args| disable_calls << args }
    task.stubs(:changed?).returns(false)
    executor.instance_variable_set(:@matcher, matcher)
  end

  describe "#replaying?" do
    it "returns true when in replaying phase" do
      assert_same true, executor.replaying?
    end

    it "returns false after replay is completed" do
      executor.replay
      assert_same false, executor.replaying?
    end
  end

  describe "#incompatible?" do
    it "returns false initially" do
      assert_same false, executor.incompatible?
    end

    it "returns true if schedule version is incompatible" do
      executor.update_state(schedule_hash.merge(schedule_version: "2.0.0"))
      executor.replay
      assert_same true, executor.incompatible?
    end
  end

  describe "#apply_command" do
    context "when command is supported" do
      it "applies the command to matching tasks" do
        executor.apply_command(command_hash)
        assert_equal 1, disable_calls.size
      end
    end

    context "when command is not supported" do
      let(:command_name) { "unsupported_command" }

      it "raises an error" do
        assert_raises(Karafka::Errors::UnsupportedCaseError) { executor.apply_command(command_hash) }
      end
    end
  end

  describe "#update_state" do
    it "updates the catchup schedule" do
      executor.update_state(schedule_hash)
      assert_equal schedule_hash, executor.instance_variable_get(:@catchup_schedule)
    end
  end

  describe "#replay" do
    context "when replaying is already done" do
      before do
        task.stubs(:snapshot)
        executor.replay
      end

      it "does not replay again" do
        executor.replay

        assert_equal 1, snapshot_calls.size
      end
    end

    context "when there is no catchup data" do
      it "snapshots immediately" do
        executor.replay
        assert_equal 1, snapshot_calls.size
      end
    end

    context "when schedule version is incompatible" do
      before do
        executor.update_state(schedule_hash.merge(schedule_version: "2.0.0"))
      end

      it "marks the schedule as incompatible" do
        executor.replay
        assert_same true, executor.incompatible?
      end
    end

    context "when there is catchup data" do
      before do
        executor.update_state(schedule_hash)
        task.stubs(:previous_time=).with { |*args| previous_time_calls << args }
        task.stubs(:enable).with { |*args| enable_calls << args }
      end

      it "updates the task state based on the catchup schedule" do
        time = Time.at(schedule_hash[:tasks][:task1][:previous_time])
        executor.replay
        assert_equal [[time]], previous_time_calls
        assert_equal 1, enable_calls.size
      end

      it "applies catchup commands" do
        executor.instance_variable_set(:@catchup_commands, [command_hash])
        executor.replay
        assert_equal 1, disable_calls.size
      end

      it "snapshots after replay" do
        executor.replay
        assert_equal 1, snapshot_calls.size
      end
    end
  end

  describe "#call" do
    context "when no tasks are changed or executable" do
      it "does not snapshot" do
        executor.call
        assert_equal [], snapshot_calls
      end
    end

    context "when a task is changed" do
      before do
        task.stubs(:changed?).returns(true)
      end

      it "snapshots after execution" do
        executor.call
        assert_equal 1, snapshot_calls.size
      end
    end

    context "when a task is executable" do
      before do
        task.stubs(:call?).returns(true)
        task.stubs(:snapshot)
      end

      it "executes the task and snapshots" do
        executor.call
        assert_equal 1, call_calls.size
        assert_equal 1, snapshot_calls.size
      end
    end
  end
end
