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
  let(:contract) { described_class.new(declarations, %w[topic_name configs configs.name]) }

  let(:declarations) do
    {
      name: { type: :string, description: "Name", required: true },
      count: { type: :integer, description: "Count", required: false },
      pattern: { type: :regexp, description: "Pattern", required: false },
      fields: { type: :string, description: "Fields", required: false },
      low: { type: :integer, description: "Low", minimum: 2 },
      high: { type: :integer, description: "High", maximum: 5 },
      both: { type: :integer, description: "Both", minimum: 2, maximum: 5 }
    }
  end

  it { assert_predicate contract.call({ name: "x" }), :success? }
  it { assert_predicate contract.call({ name: "x", count: 1, pattern: "^a" }), :success? }
  it { assert_equal({ name: "must be present" }, contract.call({}).errors) }
  it { assert_equal({ other: "is not an argument of this action" }, contract.call({ name: "x", other: 1 }).errors) }
  it { assert_equal({ name: "has a wrong type or format" }, contract.call({ name: 1 }).errors) }
  it { assert_equal({ count: "has a wrong type or format" }, contract.call({ name: "x", count: "1" }).errors) }
  it { assert_equal({ pattern: "has a wrong type or format" }, contract.call({ name: "x", pattern: "(" }).errors) }
  it { assert_equal({ pattern: "has a wrong type or format" }, contract.call({ name: "x", pattern: 1 }).errors) }

  context "when a text argument is not valid UTF-8" do
    %i[name pattern fields].each do |name|
      it "expect to reject #{name}" do
        assert_equal({ name => "has a wrong type or format" }, contract.call({ name: "x" }.merge(name => "\xFF")).errors)
      end
    end

    it { assert_predicate contract.call({ name: "ż", pattern: "ż" }), :success? }
  end

  context "when an integer is out of its range" do
    it { assert_equal({ low: "must be 2 or more" }, contract.call({ name: "x", low: 1 }).errors) }
    it { assert_equal({ high: "must be 5 or less" }, contract.call({ name: "x", high: 6 }).errors) }
    it { assert_equal({ both: "must be between 2 and 5" }, contract.call({ name: "x", both: 1 }).errors) }
    it { assert_equal({ both: "must be between 2 and 5" }, contract.call({ name: "x", both: 6 }).errors) }
    it { assert_predicate contract.call({ name: "x", low: 2, high: 5, both: 2 }), :success? }
  end

  context "when selecting output fields" do
    let(:error) { { fields: "must be one or more of: topic_name, configs, configs.name" } }

    ["topic_name", "configs", "configs.name", "topic_name, configs.name", "topic_name,"].each do |fields|
      it "expect to accept #{fields.inspect}" do
        assert_predicate contract.call({ name: "x", fields: fields }), :success?
      end
    end

    ["topic", "topic_name,other", "configs.other", "topic_name.name", "name", ".name", "configs.", "", " ", ","].each do |fields|
      it "expect to reject #{fields.inspect}" do
        assert_equal error, contract.call({ name: "x", fields: fields }).errors
      end
    end

    it { assert_equal({ fields: "has a wrong type or format" }, contract.call({ name: "x", fields: 1 }).errors) }
  end
end
