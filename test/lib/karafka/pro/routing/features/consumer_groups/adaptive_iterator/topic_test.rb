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

  describe "#adaptive_iterator" do
    context "when we use adaptive_iterator without any arguments" do
      it "expects to initialize with defaults" do
        assert_same false, topic.adaptive_iterator.active?
        assert_equal 10, topic.adaptive_iterator.safety_margin
        assert_equal :mark_as_consumed, topic.adaptive_iterator.marking_method
        assert_same true, topic.adaptive_iterator.clean_after_yielding
      end
    end

    context "when we use adaptive_iterator with custom safety margin" do
      it "expects to use the provided safety margin" do
        safety_margin = 5
        topic.adaptive_iterator(safety_margin: safety_margin)
        assert_equal safety_margin, topic.adaptive_iterator.safety_margin
      end
    end

    context "when we use custom marking method" do
      it "expects to use the provided marking method" do
        marking_method = :custom_mark_method
        topic.adaptive_iterator(marking_method: marking_method)
        assert_equal marking_method, topic.adaptive_iterator.marking_method
      end
    end

    context "when we disable clean_after_yielding" do
      it "expects clean_after_yielding to be false" do
        topic.adaptive_iterator(clean_after_yielding: false)
        assert_same false, topic.adaptive_iterator.clean_after_yielding
      end
    end
  end

  describe "#adaptive_iterator?" do
    context "when adaptive_iterator is not active" do
      before { topic.adaptive_iterator }

      it { assert_same false, topic.adaptive_iterator? }
    end
  end

  describe "#to_h" do
    it "expects to include adaptive_iterator configuration in the hash" do
      assert_equal topic.adaptive_iterator.to_h, topic.to_h[:adaptive_iterator]
    end
  end
end
