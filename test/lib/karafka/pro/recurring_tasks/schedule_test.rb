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
  let(:schedule) { described_class.new(version: version) }

  let(:version) { "1.0.0" }
  let(:task) { stub(id: "task_1").responds_like_instance_of(Karafka::Pro::RecurringTasks::Task) }

  describe "#initialize" do
    it "initializes with a given version" do
      assert_equal version, schedule.version
    end

    it "initializes with an empty tasks hash" do
      assert_empty schedule.tasks
    end
  end

  describe "#<<" do
    it "adds a task to the schedule" do
      schedule << task
      assert_equal task, schedule.find(task.id)
    end

    it "overwrites a task with the same id" do
      another_task = stub(id: "task_1").responds_like_instance_of(Karafka::Pro::RecurringTasks::Task)
      schedule << task
      schedule << another_task
      assert_equal another_task, schedule.find(task.id)
    end
  end

  describe "#each" do
    it "iterates over all tasks" do
      task2 = stub(id: "task_2").responds_like_instance_of(Karafka::Pro::RecurringTasks::Task)
      schedule << task
      schedule << task2

      yielded = []
      schedule.each { |*args| yielded << args }

      assert_equal [[task], [task2]], yielded
    end
  end

  describe "#find" do
    context "when task exists" do
      it "returns the task with the given id" do
        schedule << task
        assert_equal task, schedule.find(task.id)
      end
    end

    context "when task does not exist" do
      it "returns nil" do
        assert_nil schedule.find("non_existent_task")
      end
    end
  end

  describe "#schedule" do
    let(:task_id) { "task_1" }
    let(:cron_expression) { "* * * * *" } # Every minute

    it "creates and adds a task to the schedule" do
      assert_nil schedule.find(task_id)

      schedule.schedule(id: task_id, cron: cron_expression)

      assert_kind_of Karafka::Pro::RecurringTasks::Task, schedule.find(task_id)
    end

    it "adds a task with the correct attributes" do
      schedule.schedule(id: task_id, cron: cron_expression)
      task = schedule.find(task_id)

      assert_equal task_id, task.id
      assert_equal cron_expression, task.cron.original
    end

    it "overwrites a task with the same id if scheduled again" do
      schedule.schedule(id: task_id, cron: cron_expression)
      new_cron_expression = "0 * * * *" # Every hour

      assert_equal cron_expression, schedule.find(task_id).cron.original

      schedule.schedule(id: task_id, cron: new_cron_expression)

      assert_equal new_cron_expression, schedule.find(task_id).cron.original
    end
  end
end
