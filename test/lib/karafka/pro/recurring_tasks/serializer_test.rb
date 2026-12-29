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
  let(:serializer) { described_class.new }

  let(:task) do
    Karafka::Pro::RecurringTasks::Task.new(
      id: "task_1",
      cron: "* * * * *",
      previous_time: Time.now - 3600
    )
  end

  let(:schedule) do
    schedule = Karafka::Pro::RecurringTasks::Schedule.new(version: "1.0.0")
    schedule << task
    schedule
  end

  let(:event) do
    Karafka::Core::Monitoring::Event.new(
      :event,
      {
        task: task,
        time: 100
      }
    )
  end

  describe "#schedule" do
    it "serializes and compresses the schedule" do
      compressed_data = serializer.schedule(schedule)
      decompressed_data = Zlib::Inflate.inflate(compressed_data)
      parsed_data = JSON.parse(decompressed_data)

      assert_equal "1.0", parsed_data["schema_version"]
      assert_equal schedule.version, parsed_data["schedule_version"]
      assert_equal "schedule", parsed_data["type"]
      assert_equal(
        {
          "id" => task.id,
          "cron" => task.cron.original,
          "previous_time" => task.previous_time.to_i,
          "next_time" => task.next_time.to_i,
          "enabled" => task.enabled?
        },
        parsed_data["tasks"][task.id].slice("id", "cron", "previous_time", "next_time", "enabled")
      )
    end
  end

  describe "#command" do
    let(:command_name) { "pause" }
    let(:task_id) { "task_1" }
    let(:schedule) { Karafka::Pro::RecurringTasks::Schedule.new(version: "1.0.0") }

    before { Karafka::Pro::RecurringTasks.stubs(:schedule).returns(schedule) }

    it "serializes and compresses the command data" do
      compressed_data = serializer.command(command_name, task_id)
      decompressed_data = Zlib::Inflate.inflate(compressed_data)
      parsed_data = JSON.parse(decompressed_data)

      assert_equal "1.0", parsed_data["schema_version"]
      assert_equal schedule.version, parsed_data["schedule_version"]
      assert_equal "command", parsed_data["type"]
      assert_equal({ "name" => command_name }, parsed_data["command"].slice("name"))
      assert_equal({ "id" => task_id }, parsed_data["task"].slice("id"))
    end
  end

  describe "#log" do
    let(:schedule) { Karafka::Pro::RecurringTasks::Schedule.new(version: "1.0.0") }

    before { Karafka::Pro::RecurringTasks.stubs(:schedule).returns(schedule) }

    it "serializes and compresses the log event data" do
      compressed_data = serializer.log(event)
      decompressed_data = Zlib::Inflate.inflate(compressed_data)
      parsed_data = JSON.parse(decompressed_data)

      assert_equal "1.0", parsed_data["schema_version"]
      assert_equal schedule.version, parsed_data["schedule_version"]
      assert_equal "log", parsed_data["type"]
      assert_equal(
        {
          "id" => task.id,
          "time_taken" => event[:time],
          "result" => "success"
        },
        parsed_data["task"].slice("id", "time_taken", "result")
      )
    end

    context "when the event contains an error" do
      let(:event) do
        Karafka::Core::Monitoring::Event.new(
          :event,
          {
            task: task,
            time: 120,
            error: StandardError.new
          }
        )
      end

      it "serializes and compresses the log event data with failure result" do
        compressed_data = serializer.log(event)
        decompressed_data = Zlib::Inflate.inflate(compressed_data)
        parsed_data = JSON.parse(decompressed_data)

        assert_equal "1.0", parsed_data["schema_version"]
        assert_equal schedule.version, parsed_data["schedule_version"]
        assert_equal "log", parsed_data["type"]
        assert_equal(
          {
            "id" => task.id,
            "time_taken" => event.payload[:time],
            "result" => "failure"
          },
          parsed_data["task"].slice("id", "time_taken", "result")
        )
      end
    end

    context "when the event does not contain a time" do
      let(:event) do
        Karafka::Core::Monitoring::Event.new(
          :event,
          {
            task: task,
            error: StandardError.new
          }
        )
      end

      it "sets time_taken to -1 in the serialized data" do
        compressed_data = serializer.log(event)
        decompressed_data = Zlib::Inflate.inflate(compressed_data)
        parsed_data = JSON.parse(decompressed_data)

        assert_equal(-1, parsed_data["task"]["time_taken"])
      end
    end
  end

  describe "#serialize" do
    # Minitest reserves `hash`
    let(:raw_hash) { { key: "value" } }

    it "serializes a hash to JSON" do
      assert_equal raw_hash.to_json, serializer.send(:serialize, raw_hash)
    end
  end

  describe "#compress" do
    let(:data) { "test_data" }

    it "compresses the data using Zlib" do
      compressed_data = serializer.send(:compress, data)
      assert_equal data, Zlib::Inflate.inflate(compressed_data)
    end
  end
end
