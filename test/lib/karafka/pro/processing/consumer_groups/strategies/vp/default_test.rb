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
  it { assert_equal %i[virtual_partitions], described_class::FEATURES }

  describe "marking with a transactional producer" do
    let(:consumer) do
      strategy = described_class

      Class.new(Karafka::BaseConsumer).new.tap do |instance|
        instance.singleton_class.include(strategy)
        instance.coordinator = coordinator
        instance.client = client
        instance.producer = producer
        instance.messages = [marked_message]
      end
    end

    let(:topic) { build(:routing_topic).tap { |topic| topic.virtual_partitions(partitioner: true) } }
    let(:coordinator) { build(:processing_coordinator_pro, seek_offset: 5, topic: topic) }
    let(:marked_message) { Karafka::Messages::Seek.new(topic.name, coordinator.partition, 7) }
    let(:client) do
      stub(assignment_lost?: false, cooperatively_assigned?: true)
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end
    let(:producer) { stub(transactional?: true).responds_like_instance_of(WaterDrop::Producer) }
    let(:marking_calls) { [] }

    before do
      calls = marking_calls
      producer.define_singleton_method(:transaction) { |&block| block.call }
      producer.define_singleton_method(:transaction_mark_as_consumed) do |*args|
        calls << args
        raise Rdkafka::RdkafkaError.new(22) if calls.size == 1
      end

      consumer.stubs(:sleep)
      coordinator.virtual_offset_manager.register([7])
    end

    %i[mark_as_consumed mark_as_consumed!].each do |marking_method|
      it "expect ##{marking_method} to repeat the transaction while we keep the partition" do
        assert_same true, consumer.public_send(marking_method, marked_message)
        assert_equal [7, 7], marking_calls.map { |args| args[1].offset }
        assert_equal 8, consumer.seek_offset
      end
    end
  end
end
