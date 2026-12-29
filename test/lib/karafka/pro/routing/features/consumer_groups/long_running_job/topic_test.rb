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

  describe "#long_running_job" do
    context "when we use long_running_job without any arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.long_running_job.active?
      end
    end

    context "when we use long_running_job with active status" do
      it "expect to use proper active status" do
        topic.long_running_job(true)
        assert_same true, topic.long_running_job.active?
      end
    end

    context "when we use long_running_job multiple times with different values" do
      it "expect to use proper active status" do
        topic.long_running_job(true)
        topic.long_running_job(false)
        assert_same true, topic.long_running_job.active?
      end
    end
  end

  describe "#long_running_job?" do
    context "when active" do
      before { topic.long_running_job(true) }

      it { assert_same true, topic.long_running_job? }
    end

    context "when not active" do
      before { topic.long_running_job(false) }

      it { assert_same false, topic.long_running_job? }
    end
  end

  describe "#to_h" do
    it { assert_equal topic.long_running_job.to_h, topic.to_h[:long_running_job] }
  end
end
