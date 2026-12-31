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
  let(:cg) { build(:routing_consumer_group) }

  let(:adding_pattern) do
    cg.public_send(:pattern=, /test/) do
      consumer Class.new(Karafka::BaseConsumer)
    end
  end

  it { assert_empty cg.patterns }

  describe "#patterns and #pattern=" do
    it do
      assert_equal 0, cg.patterns.size

      adding_pattern

      assert_equal 1, cg.patterns.size
    end

    it do
      assert_equal 0, cg.topics.size

      adding_pattern

      assert_equal 1, cg.topics.size
    end

    it do
      adding_pattern

      assert_equal cg.patterns.last.name, cg.topics.last.name
    end
  end

  describe "#to_h" do
    context "when no patterns" do
      it { assert_equal [], cg.to_h[:patterns] }
    end

    context "when there are patterns" do
      let(:expected_hash) { { regexp: /test/, name: cg.topics.last.name, regexp_string: "^test" } }

      before { adding_pattern }

      it "expect to add patterns to hash" do
        assert_equal [expected_hash], cg.to_h[:patterns]
      end
    end
  end
end
