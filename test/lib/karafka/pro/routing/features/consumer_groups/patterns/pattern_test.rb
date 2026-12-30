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
  let(:pattern) { described_class.new(pattern_name, regexp, config) }

  # Minitest reserves `name`
  let(:pattern_name) { nil }
  let(:regexp) { /test_/ }
  let(:config) { proc { "some_configuration" } }

  describe "#initialize" do
    it "expect to assign the provided regexp" do
      assert_equal regexp, pattern.regexp
    end

    it "expect to generate a name" do
      assert_operator pattern.name, :start_with?, "karafka-pattern-"
    end

    it "expect to generate a unique name each time for different regexp" do
      another_pattern = described_class.new(nil, /test/, config)
      refute_equal another_pattern.name, pattern.name
    end

    context "when initialized with a selected name" do
      let(:pattern_name) { SecureRandom.uuid }

      it "expect to use it and not to generate one" do
        assert_equal pattern_name, pattern.name
      end
    end
  end

  describe "#lookup_regexp" do
    it "expect to anchor the regexp the same way librdkafka gets it" do
      assert_equal(/^test_/, pattern.lookup_regexp)
    end

    it "expect to match topic names only from their beginning" do
      assert_same true, pattern.lookup_regexp.match?("test_topic")
      assert_same false, pattern.lookup_regexp.match?("x_test_topic")
    end

    context "when the regexp uses options" do
      let(:regexp) { /test_/i }

      it "expect to keep them" do
        assert_same true, pattern.lookup_regexp.match?("TEST_topic")
      end
    end

    context "when the regexp is already anchored" do
      let(:regexp) { /^test_/ }

      it "expect to match topic names only from their beginning" do
        assert_same true, pattern.lookup_regexp.match?("test_topic")
        assert_same false, pattern.lookup_regexp.match?("x_test_topic")
      end
    end

    context "when the regexp uses alternation" do
      let(:regexp) { /a_|b_/ }

      it "expect to anchor only the first branch, the same way librdkafka gets it" do
        assert_same false, pattern.lookup_regexp.match?("x_a_")
        assert_same true, pattern.lookup_regexp.match?("x_b_")
      end
    end

    context "when the regexp has a timeout" do
      let(:regexp) { Regexp.new("test_", timeout: 1) }

      it "expect to keep it" do
        assert_equal 1, pattern.lookup_regexp.timeout
      end
    end
  end

  describe "#regexp=" do
    it "expect the lookup regexp and the subscription string to follow the new regexp" do
      pattern.regexp = /other_/
      assert_equal "^other_", pattern.regexp_string
      assert_equal(/^other_/, pattern.lookup_regexp)
    end
  end

  describe "#to_h" do
    it "expect to return a hash representation of the pattern" do
      assert_equal({
        regexp: regexp,
        name: pattern.name,
        regexp_string: "^test_"
      }, pattern.to_h)
    end

    it "expect to return a frozen hash" do
      assert_predicate pattern.to_h, :frozen?
    end
  end
end
