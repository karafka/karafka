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
  let(:max_epoch) { described_class.new }

  let(:grace_period) { 3_600 }

  describe "#initialize" do
    it "starts with a max value of -1" do
      assert_equal(-1, max_epoch.to_i)
    end
  end

  describe "#update" do
    context "when new_max is greater than the current max" do
      it "updates the max value to new_max" do
        max_epoch.update(10)
        assert_equal 10 - grace_period, max_epoch.to_i
      end

      it "does not update the max value if new_max is not greater" do
        max_epoch.update(10)
        max_epoch.update(5)
        assert_equal 10 - grace_period, max_epoch.to_i
      end
    end

    context "when new_max is equal to the current max" do
      it "does not update the max value" do
        max_epoch.update(10)
        max_epoch.update(10)
        assert_equal 10 - grace_period, max_epoch.to_i
      end
    end
  end

  describe "#to_i" do
    context "when no updates have been made" do
      it "returns the initial value of -1" do
        assert_equal(-1, max_epoch.to_i)
      end
    end

    context "when updates have been made" do
      it "returns the maximum value after updates" do
        max_epoch.update(100)
        assert_equal 100 - grace_period, max_epoch.to_i
        max_epoch.update(200)
        assert_equal 200 - grace_period, max_epoch.to_i
      end
    end
  end
end
