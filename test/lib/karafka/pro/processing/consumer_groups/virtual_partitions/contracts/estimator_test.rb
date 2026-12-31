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
  let(:contract) { described_class.new }

  let(:config) do
    {
      concurrency: 5,
      batch_size: 100,
      sample_size: 10_000,
      distribution: :consistent,
      partitioner: nil,
      reducer: nil,
      details: false,
      balanced_comparison: true
    }
  end

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when partitioner and reducer are callables" do
    before do
      config[:partitioner] = ->(message) { message.raw_key }
      config[:reducer] = ->(key) { key.to_s.sum % 5 }
    end

    it { assert_predicate contract.call(config), :success? }
  end

  context "when distribution is balanced" do
    before { config[:distribution] = :balanced }

    it { assert_predicate contract.call(config), :success? }
  end

  %i[concurrency batch_size sample_size].each do |key|
    context "when #{key} is zero" do
      before { config[key] = 0 }

      it { refute_predicate contract.call(config), :success? }
    end

    context "when #{key} is not an integer" do
      before { config[key] = 1.5 }

      it { refute_predicate contract.call(config), :success? }
    end
  end

  context "when distribution is unknown" do
    before { config[:distribution] = :random }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitioner does not respond to call" do
    before { config[:partitioner] = "key" }

    it { refute_predicate contract.call(config), :success? }

    it "explains the error" do
      assert_equal({ partitioner: "must respond to #call when given" }, contract.call(config).errors)
    end
  end

  context "when reducer does not respond to call" do
    before { config[:reducer] = 1 }

    it { refute_predicate contract.call(config), :success? }

    it "explains the error" do
      assert_equal({ reducer: "must respond to #call when given" }, contract.call(config).errors)
    end
  end

  context "when details is not a boolean" do
    before { config[:details] = "yes" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when balanced_comparison is not a boolean" do
    before { config[:balanced_comparison] = "yes" }

    it { refute_predicate contract.call(config), :success? }
  end
end
