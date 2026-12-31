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
  let(:instrument_calls) { [] }

  let(:task) do
    described_class.new(
      id: id,
      cron: cron,
      previous_time: previous_time,
      enabled: enabled,
      &executable
    )
  end

  let(:id) { "task_1" }
  let(:cron) { "* * * * *" }
  let(:previous_time) { Time.now - 3_600 }
  let(:enabled) { true }
  let(:executable) { -> { "calld" } }

  describe "#initialize" do
    it "initializes with given parameters" do
      assert_equal id, task.id
      assert_equal enabled, task.enabled?
    end

    it "parses the cron expression correctly" do
      assert_kind_of Fugit::Cron, task.cron
    end
  end

  describe "#disable" do
    before { task.disable }

    it "disables the task" do
      assert_same false, task.enabled?
    end
  end

  describe "#enable" do
    before do
      task.disable
      task.enable
    end

    it "enables the task" do
      assert_same true, task.enabled?
    end
  end

  describe "#trigger" do
    let(:enabled) { false }

    it "triggers the task execution" do
      task.trigger
      assert_same true, task.call?
    end
  end

  describe "#next_time" do
    let(:previous_time) { Time.utc(2024, 1, 1, 12, 30, 59) }

    it "calculates the next execution time correctly" do
      assert_equal Time.utc(2024, 1, 1, 12, 31, 0).to_i, task.next_time.to_i
    end
  end

  describe "#call?" do
    context "when the task is triggered" do
      before { task.trigger }

      it "returns true" do
        assert_same true, task.call?
      end
    end

    context "when the task is not enabled" do
      let(:enabled) { false }

      it "returns false" do
        assert_same false, task.call?
      end
    end

    context "when the task is enabled and due" do
      it "returns true" do
        # Read before the stub, as it uses the stubbed method
        next_time = task.next_time
        Time.stubs(:now).returns(next_time + 1)
        assert_same true, task.call?
      end
    end

    context "when the task is enabled but not due" do
      it "returns false" do
        next_time = task.next_time
        Time.stubs(:now).returns(next_time - 1)
        assert_same false, task.call?
      end
    end
  end

  describe "#changed?" do
    context "when the task has not been modified" do
      it "returns false" do
        assert_same false, task.changed?
      end
    end

    context "when the task has been modified" do
      before { task.disable }

      it "returns true" do
        assert_same true, task.changed?
      end
    end
  end

  describe "#clear" do
    before do
      task.disable
      task.clear
    end

    it "clears the changed flag" do
      assert_same false, task.changed?
    end
  end

  describe "#call" do
    before { Karafka.monitor.stubs(:instrument).with { |*args| instrument_calls << args } }

    context "when the task is executable" do
      it "calls the block and updates previous_time" do
        task.call

        assert_in_delta Time.now.to_f, task.previous_time.to_f, 1
      end

      it "instruments the execution" do
        task.call

        assert_equal 1, instrument_calls.size
      end
    end

    context "when an error occurs during execution" do
      let(:executable) { -> { raise StandardError, "Execution error" } }

      it "instruments the error occurrence" do
        task.call

        assert_equal 1, instrument_calls.size
      end
    end

    context "when the task is disabled and triggered" do
      let(:enabled) { false }

      it "resets the trigger after execution" do
        task.trigger
        task.call
        assert_same false, task.call?
      end
    end
  end

  describe "#touch" do
    it "marks the task as changed" do
      task.send(:touch)
      assert_same true, task.changed?
    end
  end

  describe "#to_h" do
    let(:casted) { task.to_h }

    it { assert_equal task.id, casted[:id] }
    it { assert_equal task.cron.original, casted[:cron] }
    it { assert_equal task.previous_time, casted[:previous_time] }
    it { assert_equal task.next_time, casted[:next_time] }
    it { assert_equal task.changed?, casted[:changed] }
    it { assert_equal task.enabled?, casted[:enabled] }
  end
end
