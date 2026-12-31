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
  let(:topic) { build(:routing_topic) }

  describe "#inline_insights" do
    context "when we use inline_insights without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.inline_insights.active?
      end
    end

    context "when we use inline_insights with a true" do
      it "expect to use proper active status" do
        topic.inline_insights(true)
        assert_same true, topic.inline_insights.active?
      end
    end

    context "when we use inline_insights via setting only required" do
      it "expect to use proper active status" do
        topic.inline_insights(required: true)
        assert_same true, topic.inline_insights.active?
        assert_same true, topic.inline_insights.required?
      end
    end

    context "when we use inline_insights multiple times with different values" do
      before do
        topic.inline_insights(true)
        topic.inline_insights(false)
      end

      it "expect to use proper active status" do
        assert_same true, topic.inline_insights.active?
      end

      it "expect not to add any filters" do
        assert_equal 0, topic.filter.factories.size
      end
    end
  end

  describe "#to_h" do
    it { assert_equal topic.inline_insights.to_h, topic.to_h[:inline_insights] }
  end
end
