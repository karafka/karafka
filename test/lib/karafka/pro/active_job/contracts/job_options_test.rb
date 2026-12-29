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
      dispatch_method: :produce_sync,
      partition_key_type: :key,
      producer: nil
    }
  end

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when there is no dispath method" do
    before { config.delete(:dispatch_method) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when there is no producer" do
    before { config.delete(:producer) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when producer does not respond to callable" do
    before { config[:producer] = 1 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when there is no partition key type" do
    before { config.delete(:partition_key_type) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when partition key type is :partition itself" do
    before { config[:partition_key_type] = :partition }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when partition key type is something unexpected" do
    before { config[:partition_key_type] = rand.to_s }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when dispatch method is not valid" do
    before { config[:dispatch_method] = rand.to_s }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when there is no dispath many method" do
    before { config.delete(:dispatch_many_method) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when dispatch many method is not valid" do
    before { config[:dispatch_many_method] = rand.to_s }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitioner is not callable" do
    before { config[:partitioner] = 1 }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when partitioner is a proc" do
    before { config[:partitioner] = -> { "1" } }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when partitioner is a callable instance" do
    let(:callable) { klass.new }

    let(:klass) do
      Class.new do
        def call(job)
          job.job_id
        end
      end
    end

    before { config[:partitioner] = callable }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when scheduled_messages_topic is present but invalid" do
    before { config[:scheduled_messages_topic] = "$%^&*()" }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when scheduled_messages_topic is a dot" do
    before { config[:scheduled_messages_topic] = "." }

    it { refute_predicate contract.call(config), :success? }
  end
end
