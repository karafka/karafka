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
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#offset_metadata" do
    context "when we use offset_metadata without any arguments" do
      it "expect to initialize with defaults" do
        assert_same true, topic.offset_metadata.active?
        refute_nil topic.offset_metadata.deserializer
      end
    end

    context "when we use offset_metadata multiple times with different values" do
      it "expect to use proper active status" do
        topic.offset_metadata(deserializer: 1)
        topic.offset_metadata(deserializer: 2)
        assert_same true, topic.offset_metadata.active?
        assert_equal 1, topic.offset_metadata.deserializer
      end
    end
  end

  describe "#offset_metadata?" do
    it { assert_same true, topic.offset_metadata? }
  end

  describe "#to_h" do
    it { assert_equal topic.offset_metadata.to_h, topic.to_h[:offset_metadata] }
  end
end
