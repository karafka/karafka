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

  describe "#direct_assignments" do
    context "when initialized without arguments" do
      it "expect to initialize with defaults" do
        assert_same false, topic.direct_assignments.active
      end
    end

    context "when initialized with specific partitions" do
      let(:partitions) { [1, 2, 3] }

      it "expect to mark as active and use given partitions" do
        topic.direct_assignments(*partitions)
        assert_same true, topic.direct_assignments.active
        assert_equal partitions.to_h { |p| [p, true] }, topic.direct_assignments.partitions
      end
    end

    context "when initialized with true" do
      it "expect to use all partitions" do
        topic.direct_assignments(true)
        assert_same true, topic.direct_assignments.active
        assert_same true, topic.direct_assignments.partitions
      end
    end

    context "when initialized with range of partitions" do
      let(:partitions) { (1..3) }

      it "expect to mark as active and use given partitions" do
        topic.direct_assignments(partitions)
        assert_same true, topic.direct_assignments.active
        assert_equal partitions.to_h { |p| [p, true] }, topic.direct_assignments.partitions
      end
    end
  end

  describe "#to_h" do
    context "when direct assignments are active" do
      before { topic.direct_assignments(1, 2, 3) }

      it { assert_equal topic.direct_assignments.to_h, topic.to_h[:direct_assignments] }
    end

    context "when direct assignments are not active" do
      before { topic.direct_assignments }

      it { assert_equal topic.direct_assignments.to_h, topic.to_h[:direct_assignments] }
    end
  end
end
