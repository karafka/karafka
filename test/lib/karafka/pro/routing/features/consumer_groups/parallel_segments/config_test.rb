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
  let(:config) do
    described_class.new(
      active: active,
      count: count,
      partitioner: partitioner,
      reducer: reducer,
      merge_key: merge_key
    )
  end

  let(:active) { true }
  let(:count) { 5 }
  let(:partitioner) { ->(message) { message.key } }
  let(:reducer) { ->(messages) { messages.last } }
  let(:merge_key) { "user_id" }

  describe "#active?" do
    context "when active" do
      it { assert_same true, config.active? }
    end

    context "when not active" do
      let(:active) { false }

      it { assert_same false, config.active? }
    end
  end

  describe "struct attributes" do
    describe "#count" do
      it { assert_equal 5, config.count }
    end

    describe "#partitioner" do
      it { assert_kind_of Proc, config.partitioner }
    end

    describe "#reducer" do
      it { assert_kind_of Proc, config.reducer }
    end

    describe "#merge_key" do
      it { assert_equal "user_id", config.merge_key }
    end
  end
end
