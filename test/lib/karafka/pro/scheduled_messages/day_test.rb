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
  let(:day) { described_class.new }

  describe "#created_at" do
    it "returns the UTC timestamp when the day object was created" do
      assert_in_delta Time.now.to_i, day.created_at, 1
    end
  end

  describe "#ends_at" do
    it "returns the UTC timestamp of the last second of the day" do
      time = Time.at(day.created_at)
      expected_end_time = Time.utc(time.year, time.month, time.day).to_i + 86_399
      assert_equal expected_end_time, day.ends_at
    end
  end

  describe "#ended?" do
    context "when the current time is before the end of the day" do
      it "returns false" do
        # Read before the stub, as it uses the stubbed method
        before_end = Time.at(day.ends_at - 1)
        Time.stubs(:now).returns(before_end)
        assert_same false, day.ended?
      end
    end

    context "when the current time is after the end of the day" do
      it "returns true" do
        after_end = Time.at(day.ends_at + 1)
        Time.stubs(:now).returns(after_end)
        assert_same true, day.ended?
      end
    end
  end
end
