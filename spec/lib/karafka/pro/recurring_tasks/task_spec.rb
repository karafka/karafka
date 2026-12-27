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

RSpec.describe_current do
  subject(:task) do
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
      expect(task.id).to eq(id)
      expect(task.enabled?).to eq(enabled)
    end

    it "parses the cron expression correctly" do
      expect(task.cron).to be_a(Fugit::Cron)
    end
  end

  describe "#disable" do
    before { task.disable }

    it "disables the task" do
      expect(task.enabled?).to be(false)
    end
  end

  describe "#enable" do
    before do
      task.disable
      task.enable
    end

    it "enables the task" do
      expect(task.enabled?).to be(true)
    end
  end

  describe "#trigger" do
    let(:enabled) { false }

    it "triggers the task execution" do
      task.trigger
      expect(task.call?).to be(true)
    end
  end

  describe "#next_time" do
    let(:previous_time) { Time.utc(2024, 1, 1, 12, 30, 59) }

    it "calculates the next execution time correctly" do
      expect(task.next_time.to_i).to eq(Time.utc(2024, 1, 1, 12, 31, 0).to_i)
    end
  end

  describe "#call?" do
    context "when the task is triggered" do
      before { task.trigger }

      it "returns true" do
        expect(task.call?).to be(true)
      end
    end

    context "when the task is not enabled" do
      let(:enabled) { false }

      it "returns false" do
        expect(task.call?).to be(false)
      end
    end

    context "when the task is enabled and due" do
      it "returns true" do
        allow(Time).to receive(:now).and_return(task.next_time + 1)
        expect(task.call?).to be(true)
      end
    end

    context "when the task is enabled but not due" do
      it "returns false" do
        allow(Time).to receive(:now).and_return(task.next_time - 1)
        expect(task.call?).to be(false)
      end
    end
  end

  describe "#changed?" do
    context "when the task has not been modified" do
      it "returns false" do
        expect(task.changed?).to be(false)
      end
    end

    context "when the task has been modified" do
      before { task.disable }

      it "returns true" do
        expect(task.changed?).to be(true)
      end
    end
  end

  describe "#clear" do
    before do
      task.disable
      task.clear
    end

    it "clears the changed flag" do
      expect(task.changed?).to be(false)
    end
  end

  describe "#call" do
    before { allow(Karafka.monitor).to receive(:instrument) }

    context "when the task is executable" do
      it "calls the block and updates previous_time" do
        task.call

        expect(task.previous_time).to be_within(1.second).of(Time.now)
      end

      it "instruments the execution" do
        task.call

        expect(Karafka.monitor).to have_received(:instrument)
      end
    end

    context "when an error occurs during execution" do
      let(:executable) { -> { raise StandardError, "Execution error" } }

      it "instruments the error occurrence" do
        task.call

        expect(Karafka.monitor).to have_received(:instrument)
      end
    end

    context "when the task is disabled and triggered" do
      let(:enabled) { false }

      it "resets the trigger after execution" do
        task.trigger
        task.call
        expect(task.call?).to be(false)
      end
    end
  end

  describe "#touch" do
    it "marks the task as changed" do
      task.send(:touch)
      expect(task.changed?).to be(true)
    end
  end

  describe "#to_h" do
    subject(:casted) { task.to_h }

    it { expect(casted[:id]).to eq(task.id) }
    it { expect(casted[:cron]).to eq(task.cron.original) }
    it { expect(casted[:previous_time]).to eq(task.previous_time) }
    it { expect(casted[:next_time]).to eq(task.next_time) }
    it { expect(casted[:changed]).to eq(task.changed?) }
    it { expect(casted[:enabled]).to eq(task.enabled?) }
  end
end
