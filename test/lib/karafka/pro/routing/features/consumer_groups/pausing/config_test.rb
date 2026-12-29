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
  let(:config) do
    described_class.new(
      active: active,
      timeout: timeout,
      max_timeout: max_timeout,
      with_exponential_backoff: with_exponential_backoff
    )
  end

  let(:active) { true }
  let(:timeout) { 1_000 }
  let(:max_timeout) { 5_000 }
  let(:with_exponential_backoff) { true }

  describe "#active?" do
    context "when active is true" do
      let(:active) { true }

      it { assert_same true, config.active? }
    end

    context "when active is false" do
      let(:active) { false }

      it { assert_same false, config.active? }
    end
  end

  describe "#with_exponential_backoff?" do
    context "when with_exponential_backoff is true" do
      let(:with_exponential_backoff) { true }

      it { assert_same true, config.with_exponential_backoff? }
    end

    context "when with_exponential_backoff is false" do
      let(:with_exponential_backoff) { false }

      it { assert_same false, config.with_exponential_backoff? }
    end
  end

  describe "#timeout" do
    it { assert_equal timeout, config.timeout }
  end

  describe "#max_timeout" do
    it { assert_equal max_timeout, config.max_timeout }
  end

  describe "#to_h" do
    it "returns a hash with all config attributes" do
      hash = config.to_h
      assert_equal active, hash[:active]
      assert_equal timeout, hash[:timeout]
      assert_equal max_timeout, hash[:max_timeout]
      assert_equal with_exponential_backoff, hash[:with_exponential_backoff]
    end
  end
end
