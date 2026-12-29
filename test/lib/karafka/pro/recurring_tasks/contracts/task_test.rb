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
  let(:contract) { described_class.new }

  let(:task) do
    {
      id: "task_1",
      cron: "* * * * *",
      enabled: true,
      changed: false,
      previous_time: 1_679_334_800
    }
  end

  context "when task is valid" do
    it { assert_predicate contract.call(task), :success? }
  end

  context "when id does not match the required format" do
    before { task[:id] = "invalid id!" }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when id is not a string" do
    before { task[:id] = 12_345 }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when cron is an empty string" do
    before { task[:cron] = "" }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when cron is not a string" do
    before { task[:cron] = 12_345 }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when enabled is nil" do
    before { task[:enabled] = nil }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when enabled is not a boolean" do
    before { task[:enabled] = "true" }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when changed is nil" do
    before { task[:changed] = nil }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when changed is not a boolean" do
    before { task[:changed] = "false" }

    it { refute_predicate contract.call(task), :success? }
  end

  context "when previous_time is not numeric" do
    before { task[:previous_time] = "not numeric" }

    it { refute_predicate contract.call(task), :success? }
  end
end
