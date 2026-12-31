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
  let(:produce_async_calls) { [] }
  let(:produce_many_sync_calls) { [] }

  let(:dispatcher) { described_class.new(topic, partition) }

  let(:prefix) { rand.to_s }
  let(:topic) { "#{prefix}messages" }
  let(:partition) { rand(100) }
  let(:producer) { Karafka.producer }
  let(:tracker) { Karafka::Pro::ScheduledMessages::Tracker.new }
  let(:serializer) { Karafka::Pro::ScheduledMessages::Serializer.new }
  let(:schema_version) { Karafka::Pro::ScheduledMessages::SCHEMA_VERSION }
  let(:key) { rand.to_s }

  let(:raw_headers) do
    {
      "special" => "header",
      "schedule_target_topic" => "target_topic",
      "schedule_target_partition" => 2,
      "schedule_target_key" => "4",
      "schedule_target_partition_key" => "pk"
    }
  end

  # Minitest reserves `message`
  let(:scheduled_message) do
    create(
      :messages_message,
      topic: topic,
      partition: partition,
      raw_key: key,
      raw_headers: raw_headers
    )
  end

  before do
    producer.stubs(:produce_async).with { |*args| produce_async_calls << args }
    producer.stubs(:produce_many_sync).with { |*args| produce_many_sync_calls << args }
    serializer.class.stubs(:new).returns(serializer)
  end

  describe "#<<" do
    let(:buffer) { dispatcher.buffer }
    let(:piped) { buffer[0] }
    let(:tombstone) { buffer[1] }

    before { dispatcher << scheduled_message }

    it { assert_equal 2, buffer.size }
    it { assert_equal "target_topic", piped[:topic] }
    it { assert_equal 2, piped[:partition] }
    it { assert_equal "pk", piped[:partition_key] }
    it { assert_equal "4", piped[:key] }
    it { assert_equal topic, piped[:headers]["schedule_source_topic"] }
    it { assert_equal partition.to_s, piped[:headers]["schedule_source_partition"] }
    it { assert_equal scheduled_message.offset.to_s, piped[:headers]["schedule_source_offset"] }
    it { assert_equal scheduled_message.key, piped[:headers]["schedule_source_key"] }
    it { assert_equal topic, tombstone[:topic] }
    it { assert_equal partition, tombstone[:partition] }
    it { assert_nil tombstone[:payload] }
    it { assert_equal scheduled_message.key, tombstone[:key] }
    it { assert_equal "tombstone", tombstone[:headers]["schedule_source_type"] }
    it { assert_equal schema_version, tombstone[:headers]["schedule_schema_version"] }

    context "when key is not available" do
      let(:raw_headers) do
        {
          "special" => "header",
          "schedule_target_topic" => "target_topic",
          "schedule_target_partition" => 2,
          "schedule_target_partition_key" => "pk"
        }
      end

      before do
        buffer.clear
        dispatcher << scheduled_message
      end

      it { assert_same false, piped.key?(:key) }
    end
  end

  describe "#flush" do
    before { dispatcher << scheduled_message }

    it "expect to dispatch all 3 messages" do
      messages = dispatcher.buffer.dup
      dispatcher.flush { |_keys| nil }
      assert_equal [[messages]], produce_many_sync_calls
      assert_empty dispatcher.buffer
    end

    it "expect to raise InvalidFlushError when called without a block" do
      error = assert_raises(Karafka::Pro::ScheduledMessages::Errors::InvalidFlushError) { dispatcher.flush }

      assert_match(/requires a block/, error.message)
    end

    context "when flush_batch_size is odd" do
      let(:message1) do
        create(:messages_message, topic: topic, partition: partition, raw_key: "k0", raw_headers: raw_headers)
      end

      let(:message2) do
        create(:messages_message, topic: topic, partition: partition, raw_key: "k1", raw_headers: raw_headers)
      end

      before do
        # 1 would split every single target/tombstone pair across its own chunk if the dispatcher
        # did not round up to an even chunk size
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(1)

        dispatcher.buffer.clear
        dispatcher.instance_variable_get(:@keys).clear
        dispatcher << message1
        dispatcher << message2
      end

      it "expect never to split a message's target from its own tombstone across chunks" do
        yielded = []
        dispatcher.flush { |keys| yielded << keys }

        assert_equal [[message1.key, message1.key], [message2.key, message2.key]], yielded
      end
    end

    context "when dispatching in multiple chunks" do
      let(:message1) do
        create(:messages_message, topic: topic, partition: partition, raw_key: "k0", raw_headers: raw_headers)
      end

      let(:message2) do
        create(:messages_message, topic: topic, partition: partition, raw_key: "k1", raw_headers: raw_headers)
      end

      before do
        # One message per chunk (each `<<` buffers a target + a tombstone => 2 entries)
        Karafka::App.config.scheduled_messages.stubs(:flush_batch_size).returns(2)

        # Reset both the buffer and the aligned keys seeded by the outer `before`
        dispatcher.buffer.clear
        dispatcher.instance_variable_get(:@keys).clear
        dispatcher << message1
        dispatcher << message2
      end

      it "yields the keys of each chunk once it is confirmed delivered" do
        yielded = []
        dispatcher.flush { |keys| yielded << keys }

        assert_equal [[message1.key, message1.key], [message2.key, message2.key]], yielded
      end

      it "reports the confirmed chunk before a later chunk's failure propagates" do
        producer.stubs(:produce_many_sync).returns(nil).then.raises("boom")

        yielded = []

        error = assert_raises(RuntimeError) { dispatcher.flush { |keys| yielded << keys } }

        assert_equal "boom", error.message

        # Only the first, successfully-produced chunk is reported, so the consumer evicts just
        # those keys and does not re-dispatch them next tick
        assert_equal [[message1.key, message1.key]], yielded

        # The not-yet-produced entries are dropped so the next tick (which re-buffers them from the
        # daily buffer) does not dispatch them twice
        assert_empty dispatcher.buffer
      end
    end
  end

  describe "#state" do
    before do
      serializer.stubs(:state).with(tracker).returns(serializer_result)
      tracker.state = "loading"
    end

    let(:serializer_result) { rand.to_s }
    let(:expected) do
      {
        topic: "#{topic}_states",
        payload: serializer_result,
        key: "loading_state",
        partition: partition,
        headers: { "zlib" => "true" }
      }
    end

    it "expect to dispatch sync with proper details and to proper target topic partition" do
      dispatcher.state(tracker)

      assert_equal [[expected]], produce_async_calls
    end
  end
end
