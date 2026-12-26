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

RSpec.describe_current do
  subject(:patterns) { described_class.new([]) }

  let(:pattern_class) { Karafka::Pro::Routing::Features::ConsumerGroups::Patterns::Pattern }

  describe "#find" do
    let(:topic_name) { "test_topic" }
    let(:matching_pattern) { pattern_class.new(nil, /test_/, -> {}) }
    let(:non_matching_pattern) { pattern_class.new(nil, /not_matching_/, -> {}) }

    before do
      patterns << non_matching_pattern
      patterns << matching_pattern
    end

    it "expects to find a pattern matching the topic name" do
      expect(patterns.find(topic_name)).to eq(matching_pattern)
    end

    context "when multiple patterns match" do
      let(:another_matching_pattern) { pattern_class.new(nil, /test_t/, -> {}) }

      before { patterns << another_matching_pattern }

      it "expects to return the first matching pattern" do
        expect(patterns.find(topic_name)).to eq(matching_pattern)
      end
    end

    context "when an earlier pattern matches the topic name only in the middle of it" do
      let(:topic_name) { "tenant_admin_x" }
      let(:mid_name_pattern) { pattern_class.new(nil, /admin_.*/, -> {}) }
      let(:anchored_pattern) { pattern_class.new(nil, /tenant_.*/, -> {}) }

      before do
        patterns << mid_name_pattern
        patterns << anchored_pattern
      end

      it "expects to skip the mid-name match and return the anchored pattern" do
        expect(patterns.find(topic_name)).to eq(anchored_pattern)
      end
    end

    context "when an earlier pattern with options matches the topic name mid-name" do
      let(:topic_name) { "tenant_admin_x" }
      let(:ignore_case_pattern) { pattern_class.new(nil, /ADMIN_.*/i, -> {}) }
      let(:anchored_pattern) { pattern_class.new(nil, /tenant_.*/, -> {}) }

      before do
        patterns << ignore_case_pattern
        patterns << anchored_pattern
      end

      it "expects to keep the options and skip the mid-name match" do
        expect(patterns.find(topic_name)).to eq(anchored_pattern)
      end
    end

    context "when a topic name matches an options pattern from its beginning" do
      let(:topic_name) { "admin_x" }
      let(:ignore_case_pattern) { pattern_class.new(nil, /ADMIN_.*/i, -> {}) }

      before { patterns << ignore_case_pattern }

      it "expects to find it" do
        expect(patterns.find(topic_name)).to eq(ignore_case_pattern)
      end
    end

    context "when a pattern regexp is already anchored" do
      let(:topic_name) { "test_topic" }
      let(:matching_pattern) { pattern_class.new(nil, /^test_/, -> {}) }

      it "expects to find the pattern" do
        expect(patterns.find(topic_name)).to eq(matching_pattern)
      end
    end

    context "when a pattern regexp is reassigned" do
      let(:reassigned_pattern) { pattern_class.new(nil, /aaa_/, -> {}) }

      before do
        reassigned_pattern.regexp = /bbb_/
        patterns << reassigned_pattern
      end

      it "expects find and the subscription string to follow the new regexp" do
        expect(reassigned_pattern.regexp_string).to eq("^bbb_")
        expect(patterns.find("bbb_1")).to eq(reassigned_pattern)
        expect(patterns.find("aaa_1")).to be_nil
      end
    end

    context "when no pattern matches" do
      let(:topic_name) { "unmatched_topic" }

      it { expect(patterns.find(topic_name)).to be_nil }
    end
  end
end
