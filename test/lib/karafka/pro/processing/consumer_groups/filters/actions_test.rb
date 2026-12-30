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
  # Minimal host exposing a settable `#action`, the way filters and the applier do
  let(:host_class) do
    Class.new do
      include Karafka::Pro::Processing::ConsumerGroups::Filters::Actions

      attr_accessor :action

      def initialize(action)
        @action = action
      end
    end
  end

  describe "action values" do
    it "exposes :skip via .skip" do
      assert_equal :skip, described_class.skip
    end

    it "exposes :pause via .pause" do
      assert_equal :pause, described_class.pause
    end

    it "exposes :seek via .seek" do
      assert_equal :seek, described_class.seek
    end
  end

  describe "ALL" do
    it "lists every supported action" do
      assert_equal %i[skip pause seek], described_class::ALL
    end

    it "is built from the action value methods" do
      assert_equal [described_class.skip, described_class.pause, described_class.seek], described_class::ALL
    end

    it "is frozen" do
      assert_predicate described_class::ALL, :frozen?
    end
  end

  describe "predicates" do
    it "resolves #skip? only for :skip" do
      assert_same true, host_class.new(:skip).skip?
      assert_same false, host_class.new(:pause).skip?
      assert_same false, host_class.new(:seek).skip?
    end

    it "resolves #pause? only for :pause" do
      assert_same true, host_class.new(:pause).pause?
      assert_same false, host_class.new(:skip).pause?
      assert_same false, host_class.new(:seek).pause?
    end

    it "resolves #seek? only for :seek" do
      assert_same true, host_class.new(:seek).seek?
      assert_same false, host_class.new(:skip).seek?
      assert_same false, host_class.new(:pause).seek?
    end
  end
end
