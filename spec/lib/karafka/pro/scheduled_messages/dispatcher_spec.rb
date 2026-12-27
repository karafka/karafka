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
  subject(:dispatcher) { described_class.new(topic, partition) }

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

  let(:message) do
    create(
      :messages_message,
      topic: topic,
      partition: partition,
      raw_key: key,
      raw_headers: raw_headers
    )
  end

  before do
    allow(producer).to receive(:produce_async)
    allow(producer).to receive(:produce_many_sync)
    allow(serializer.class).to receive(:new).and_return(serializer)
  end

  describe "#<<" do
    let(:buffer) { dispatcher.buffer }
    let(:piped) { buffer[0] }
    let(:tombstone) { buffer[1] }

    before { dispatcher << message }

    it { expect(buffer.size).to eq(2) }
    it { expect(piped[:topic]).to eq("target_topic") }
    it { expect(piped[:partition]).to eq(2) }
    it { expect(piped[:partition_key]).to eq("pk") }
    it { expect(piped[:key]).to eq("4") }
    it { expect(piped[:headers]["schedule_source_topic"]).to eq(topic) }
    it { expect(piped[:headers]["schedule_source_partition"]).to eq(partition.to_s) }
    it { expect(piped[:headers]["schedule_source_offset"]).to eq(message.offset.to_s) }
    it { expect(piped[:headers]["schedule_source_key"]).to eq(message.key) }
    it { expect(tombstone[:topic]).to eq(topic) }
    it { expect(tombstone[:partition]).to eq(partition) }
    it { expect(tombstone[:payload]).to be_nil }
    it { expect(tombstone[:key]).to eq(message.key) }
    it { expect(tombstone[:headers]["schedule_source_type"]).to eq("tombstone") }
    it { expect(tombstone[:headers]["schedule_schema_version"]).to eq(schema_version) }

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
        dispatcher << message
      end

      it { expect(piped.key?(:key)).to be(false) }
    end
  end

  describe "#flush" do
    before { dispatcher << message }

    it "expect to dispatch all 3 messages" do
      messages = dispatcher.buffer.dup
      dispatcher.flush { |_keys| nil }
      expect(producer).to have_received(:produce_many_sync).with(messages)
      expect(dispatcher.buffer).to be_empty
    end

    it "expect to raise InvalidFlushError when called without a block" do
      expect { dispatcher.flush }.to raise_error(
        Karafka::Pro::ScheduledMessages::Errors::InvalidFlushError,
        /requires a block/
      )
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
        allow(Karafka::App.config.scheduled_messages).to receive(:flush_batch_size).and_return(1)

        dispatcher.buffer.clear
        dispatcher.instance_variable_get(:@keys).clear
        dispatcher << message1
        dispatcher << message2
      end

      it "expect never to split a message's target from its own tombstone across chunks" do
        yielded = []
        dispatcher.flush { |keys| yielded << keys }

        expect(yielded).to eq([[message1.key, message1.key], [message2.key, message2.key]])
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
        allow(Karafka::App.config.scheduled_messages).to receive(:flush_batch_size).and_return(2)

        # Reset both the buffer and the aligned keys seeded by the outer `before`
        dispatcher.buffer.clear
        dispatcher.instance_variable_get(:@keys).clear
        dispatcher << message1
        dispatcher << message2
      end

      it "yields the keys of each chunk once it is confirmed delivered" do
        yielded = []
        dispatcher.flush { |keys| yielded << keys }

        expect(yielded).to eq([[message1.key, message1.key], [message2.key, message2.key]])
      end

      it "reports the confirmed chunk before a later chunk's failure propagates" do
        call = 0
        allow(producer).to receive(:produce_many_sync) do
          call += 1
          raise("boom") if call == 2
        end

        yielded = []

        expect do
          dispatcher.flush { |keys| yielded << keys }
        end.to raise_error("boom")

        # Only the first, successfully-produced chunk is reported, so the consumer evicts just
        # those keys and does not re-dispatch them next tick
        expect(yielded).to eq([[message1.key, message1.key]])

        # The not-yet-produced entries are dropped so the next tick (which re-buffers them from the
        # daily buffer) does not dispatch them twice
        expect(dispatcher.buffer).to be_empty
      end
    end
  end

  describe "#state" do
    before do
      allow(serializer).to receive(:state).with(tracker).and_return(serializer_result)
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

      expect(producer)
        .to have_received(:produce_async)
        .with(expected)
    end
  end
end
