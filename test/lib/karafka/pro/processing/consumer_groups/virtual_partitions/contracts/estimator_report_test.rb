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

  let(:format_version) { Karafka::Pro::Processing::ConsumerGroups::VirtualPartitions::Estimator::FORMAT_VERSION }
  let(:version_message) do
    "must match the format this Karafka version builds. " \
      "Generate the report again with this Karafka version"
  end
  let(:report) do
    {
      "format_version" => format_version,
      "topic_name" => "orders",
      "settings" => { "concurrency" => 5 },
      "partitions" => { "0" => { "messages" => 10 } },
      "summary" => { "batches" => 1, "active_vps" => { "5" => 1 } }
    }
  end

  context "when report is valid" do
    it { assert_predicate contract.call(report), :success? }
  end

  context "when only format_version is present" do
    let(:report) { { "format_version" => format_version } }

    it { assert_predicate contract.call(report), :success? }
  end

  context "when the optional sections are null" do
    before do
      report["settings"] = nil
      report["partitions"] = nil
      report["summary"] = nil
    end

    it { assert_predicate contract.call(report), :success? }
  end

  context "when format_version is missing" do
    before { report.delete("format_version") }

    it "explains the error" do
      assert_equal({ format_version: "must be present. Generate the report again with this Karafka version" }, contract.call(report).errors)
    end
  end

  context "when report is not a Hash" do
    it { assert_equal %i[format_version], contract.call([]).errors.keys }
  end

  [0, 2, "1", 1.0, nil].each do |version|
    context "when format_version is #{version.inspect}" do
      before { report["format_version"] = version }

      it "explains the error" do
        assert_equal({ format_version: version_message }, contract.call(report).errors)
      end
    end
  end

  context "when settings is not an object" do
    before { report["settings"] = "x" }

    it { assert_equal({ settings: "must be an object" }, contract.call(report).errors) }
  end

  context "when partitions is not an object" do
    before { report["partitions"] = [1, 2] }

    it "explains the error" do
      assert_equal({ partitions: "must be an object with an object per partition" }, contract.call(report).errors)
    end
  end

  context "when a partition is null" do
    before { report["partitions"] = { "0" => nil } }

    it "explains the error" do
      assert_equal({ partitions: "must be an object with an object per partition" }, contract.call(report).errors)
    end
  end

  context "when summary is not an object" do
    before { report["summary"] = 1 }

    it { assert_equal({ summary: "must be an object" }, contract.call(report).errors) }
  end

  context "when summary active_vps is not an object" do
    before { report["summary"]["active_vps"] = [1] }

    it { assert_equal({ "summary.active_vps": "must be an object" }, contract.call(report).errors) }
  end

  [[1], true, "1", 1.5].each do |batches|
    context "when summary batches is #{batches.inspect}" do
      before { report["summary"]["batches"] = batches }

      it { assert_equal({ "summary.batches": "must be an integer" }, contract.call(report).errors) }
    end
  end
end
