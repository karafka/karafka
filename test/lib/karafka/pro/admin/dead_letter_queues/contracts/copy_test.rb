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
      topic_name: "dlq",
      target_topic_name: nil,
      partitions: nil,
      start_offset: 0,
      end_offset: nil,
      producer: nil,
      custom_kafka: false
    }
  end

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when all the optional values are set" do
    before { config.merge!(target_topic_name: "target", partitions: [0, 2], end_offset: 10) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when start_offset is a time" do
    before { config[:start_offset] = Time.now }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when topic_name is missing" do
    before { config.delete(:topic_name) }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when topic_name is empty" do
    before { config[:topic_name] = "" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when topic_name is a symbol" do
    before { config[:topic_name] = :dlq }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when target_topic_name is empty" do
    before { config[:target_topic_name] = "" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitions is empty" do
    before { config[:partitions] = [] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitions contain a negative partition" do
    before { config[:partitions] = [0, -1] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitions contain duplicates" do
    before { config[:partitions] = [0, 0] }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when kafka is custom and there is no producer" do
    before { config[:custom_kafka] = true }

    it { refute_predicate contract.call(config), :success? }
    it { assert_equal({ producer: "producer must be provided with a custom kafka configuration" }, contract.call(config).errors) }
  end

  context "when kafka is custom and a producer is given" do
    before { config.merge!(custom_kafka: true, producer: Karafka.producer) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when partitions is not an array" do
    before { config[:partitions] = 0 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when start_offset is negative" do
    before { config[:start_offset] = -1 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when start_offset is nil" do
    before { config[:start_offset] = nil }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when end_offset is negative" do
    before { config[:end_offset] = -1 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when end_offset is not an integer" do
    before { config[:end_offset] = "10" }

    it { refute_predicate contract.call(config), :success? }
  end
end
