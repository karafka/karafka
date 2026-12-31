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
  let(:produce_async_calls) { [] }

  let(:producer) { Karafka.producer }
  let(:topics) { Karafka::App.config.recurring_tasks.topics }
  let(:serializer) { Karafka::Pro::RecurringTasks::Serializer.new }
  let(:schedule_payload) { "serialized_schedule_payload" }
  let(:command_payload) { "serialized_command_payload" }
  let(:log_payload) { "serialized_log_payload" }
  let(:task_id) { "task_1" }
  let(:command_name) { "command_name" }
  let(:schedules_topic) { "karafka_recurring_tasks_schedules" }
  let(:logs_topic) { "karafka_recurring_tasks_logs" }
  let(:event) do
    {
      task: Karafka::Pro::RecurringTasks::Task.new(id: task_id, cron: "* * * * *")
    }
  end

  before do
    # Built before the stub, as it uses the stubbed method
    serializer
    Karafka::Pro::RecurringTasks::Serializer.stubs(:new).returns(serializer)
    producer.stubs(:produce_async).with { |*args| produce_async_calls << args }
    serializer.stubs(
      schedule: schedule_payload,
      command: command_payload,
      log: log_payload
    )
  end

  describe ".schedule" do
    it "produces a schedule snapshot to Kafka" do
      described_class.schedule

      assert_equal [[{ topic: schedules_topic,
                       key: "state:schedule",
                       partition: 0,
                       payload: schedule_payload,
                       headers: { "zlib" => "true" } }]], produce_async_calls
    end
  end

  describe ".command" do
    it "produces a command request to Kafka" do
      described_class.command(command_name, task_id)

      assert_equal [[{ topic: schedules_topic,
                       key: "command:#{command_name}:#{task_id}",
                       partition: 0,
                       payload: command_payload,
                       headers: { "zlib" => "true" } }]], produce_async_calls
    end
  end

  describe ".log" do
    it "produces a task execution log record to Kafka" do
      described_class.log(event)

      assert_equal [[{ topic: logs_topic,
                       key: task_id,
                       partition: 0,
                       payload: log_payload,
                       headers: { "zlib" => "true" } }]], produce_async_calls
    end
  end

  describe ".produce" do
    it "produces a message to Kafka with the correct parameters" do
      topic = "topic"
      key = "key"
      payload = "payload"

      described_class.send(:produce, topic, key, payload)

      assert_equal [[{ topic: topic,
                       key: key,
                       partition: 0,
                       payload: payload,
                       headers: { "zlib" => "true" } }]], produce_async_calls
    end
  end

  describe ".producer" do
    it "returns the recurring tasks producer" do
      assert_equal producer, described_class.send(:producer)
    end
  end

  describe ".topics" do
    it "returns the recurring tasks topics" do
      assert_equal topics, described_class.send(:topics)
    end
  end

  describe ".serializer" do
    it "returns a new instance of the Serializer" do
      assert_equal serializer, described_class.send(:serializer)
    end
  end
end
