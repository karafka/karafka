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

# end-to-end specs in the integration suite
describe_current do
  let(:produce_async_calls) { [] }
  let(:produce_sync_calls) { [] }
  let(:produce_many_async_calls) { [] }
  let(:produce_many_sync_calls) { [] }

  let(:consumer_class) do
    topic_reference = build(:routing_topic)

    Class.new(Karafka::BaseConsumer) do
      include Karafka::Pro::Processing::ConsumerGroups::Piping::Consumer

      define_method :topic do
        topic_reference
      end
    end
  end

  let(:topic) { "test_topic" }

  # Minitest reserves `message`
  let(:consumed_message) do
    build(
      :messages_message,
      topic: topic,
      partition: 1,
      raw_key: "key",
      raw_payload: "message_payload"
    )
  end

  let(:consumer_instance) { consumer_class.new }

  describe "#pipe_async" do
    before { consumer_instance.stubs(:produce_async).with { |*args| produce_async_calls << args } }

    it "calls produce_async with the correct message" do
      consumer_instance.pipe_async(topic: topic, message: consumed_message)

      expected = { topic: topic, key: "key", payload: "message_payload" }

      assert_equal 1, produce_async_calls.size
      assert_equal expected, produce_async_calls.first.first.slice(:topic, :key, :payload)
    end

    it "adds the source headers with the DLQ header names" do
      consumer_instance.pipe_async(topic: "target_topic", message: consumed_message)

      expected = consumed_message.raw_headers.merge(
        "source_topic" => topic,
        "source_partition" => "1",
        "source_offset" => consumed_message.offset.to_s,
        "source_consumer_group" => consumer_instance.topic.group.id
      )

      assert_equal 1, produce_async_calls.size
      assert_equal expected, produce_async_calls.first.first[:headers]
    end

    context "when there is no key" do
      let(:consumed_message) do
        build(
          :messages_message,
          topic: topic,
          partition: 1,
          raw_payload: "message_payload"
        )
      end

      it "calls produce_sync with the partition as a key" do
        consumer_instance.pipe_async(topic: topic, message: consumed_message)

        expected = { topic: topic, key: "1", payload: "message_payload" }

        assert_equal 1, produce_async_calls.size
        assert_equal expected, produce_async_calls.first.first.slice(:topic, :key, :payload)
      end
    end
  end

  describe "#pipe_sync" do
    before { consumer_instance.stubs(:produce_sync).with { |*args| produce_sync_calls << args } }

    it "calls produce_sync with the correct message" do
      consumer_instance.pipe_sync(topic: topic, message: consumed_message)

      expected = { topic: topic, key: "key", payload: "message_payload" }

      assert_equal 1, produce_sync_calls.size
      assert_equal expected, produce_sync_calls.first.first.slice(:topic, :key, :payload)
    end

    context "when there is no key" do
      let(:consumed_message) do
        build(
          :messages_message,
          topic: topic,
          partition: 1,
          raw_payload: "message_payload"
        )
      end

      it "calls produce_sync with the partition as a key" do
        consumer_instance.pipe_sync(topic: topic, message: consumed_message)

        expected = { topic: topic, key: "1", payload: "message_payload" }

        assert_equal 1, produce_sync_calls.size
        assert_equal expected, produce_sync_calls.first.first.slice(:topic, :key, :payload)
      end
    end
  end

  describe "#pipe_many_async" do
    before { consumer_instance.stubs(:produce_many_async).with { |*args| produce_many_async_calls << args } }

    it "calls produce_many_async with the correct messages" do
      messages = [consumed_message, consumed_message]
      consumer_instance.pipe_many_async(topic: topic, messages: messages)

      assert_equal [[Array]], produce_many_async_calls.map { |args| args.map(&:class) }
    end
  end

  describe "#pipe_many_sync" do
    before { consumer_instance.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args } }

    it "calls produce_many_sync with the correct messages" do
      messages = [consumed_message, consumed_message]
      consumer_instance.pipe_many_sync(topic: topic, messages: messages)

      assert_equal [[Array]], produce_many_sync_calls.map { |args| args.map(&:class) }
    end
  end
end
