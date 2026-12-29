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
  it { assert_operator described_class, :<, Karafka::Processing::ConsumerGroups::Partitioner }

  let(:partitioner) { described_class.new(subscription_group) }

  let(:subscription_group) { build(:routing_subscription_group) }
  let(:concurrency) { 1 }
  let(:coordinator) { build(:processing_coordinator_pro) }
  let(:topic) { subscription_group.topics.first }
  let(:messages) { Array.new(100) { build(:messages_message) } }
  let(:original_concurrency) { Karafka::App.config.concurrency }

  before do
    original_concurrency
    Karafka::App.config.concurrency = concurrency
  end

  after { Karafka::App.config.concurrency = original_concurrency }

  context "when we do not use virtual partitions" do
    it "expect to yield with 0 and input messages" do
      yielded = []
      partitioner.call(topic.name, messages, coordinator) { |*args| yielded << args }

      assert_equal [[0, messages]], yielded
    end
  end

  context "when we use virtual partitions but we only use one thread" do
    before { topic.virtual_partitions(partitioner: ->(_) { rand }) }

    it "expect to yield with 0 and input messages" do
      yielded = []
      partitioner.call(topic.name, messages, coordinator) { |*args| yielded << args }

      assert_equal [[0, messages]], yielded
    end
  end

  context "when we use virtual partitions and we use many threads" do
    let(:concurrency) { 5 }
    let(:yielded) do
      yielded = []
      partitioner.call(topic.name, messages, coordinator) { |*args| yielded << args }
      yielded
    end

    before { topic.virtual_partitions(partitioner: ->(_) { rand }) }

    it "expect to use all the threads" do
      assert_equal((0..4).to_a, yielded.map(&:first).sort)
    end

    it "expect to have unique messages in all the groups" do
      assert_equal [], yielded.map(&:last).reduce(:&)
    end

    it "expect to maintain the order based on the offsets" do
      yielded.each do |_, messages|
        messages.each_slice(2) do |m1, m2|
          assert_operator m1.offset, :<, m2.offset if m2
        end
      end
    end

    it "expect to have unique groups" do
      assert_equal yielded.map(&:first).uniq, yielded.map(&:first)
    end
  end

  context "when we use virtual partitions and partitioner fails" do
    let(:concurrency) { 5 }
    let(:yielded) do
      yielded = []
      partitioner.call(topic.name, messages, coordinator) { |*args| yielded << args }
      yielded
    end

    before { topic.virtual_partitions(partitioner: ->(_) { raise }) }

    it "expect to use one thread" do
      assert_equal [0], yielded.map(&:first).sort
    end

    it "expect to maintain the order based on the offsets" do
      yielded.each do |_, messages|
        messages.each_slice(2) do |m1, m2|
          assert_operator m1.offset, :<, m2.offset if m2
        end
      end
    end

    it "expect to have unique groups" do
      assert_equal yielded.map(&:first).uniq, yielded.map(&:first)
    end
  end

  context "when partitioner would create more partitions than threads" do
    let(:concurrency) { 5 }
    let(:yielded) do
      yielded = []
      partitioner.call(topic.name, messages, coordinator) { |*args| yielded << args }
      yielded
    end

    before { topic.virtual_partitions(partitioner: ->(_) { SecureRandom.hex(6) }) }

    it "expect to use all the threads" do
      assert_equal((0..4).to_a, yielded.map(&:first).sort)
    end

    it "expect to have unique messages in all the groups" do
      assert_equal [], yielded.map(&:last).reduce(:&)
    end

    it "expect to maintain the order based on the offsets" do
      yielded.each do |_, messages|
        messages.each_slice(2) do |m1, m2|
          assert_operator m1.offset, :<, m2.offset if m2
        end
      end
    end

    it "expect to have unique groups" do
      assert_equal yielded.map(&:first).uniq, yielded.map(&:first)
    end
  end
end
