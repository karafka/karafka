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
  subject(:consumer) { described_class.new }

  let(:topic) { instance_double(Karafka::Routing::Topic, name: "schedules") }
  let(:dispatcher) { instance_double(Karafka::Pro::ScheduledMessages::Dispatcher, state: nil) }
  let(:dispatched) { [] }
  # Fixed, so the day never ends during the spec
  let(:now) { Time.utc(2026, 1, 15, 12) }
  let(:today) { now.to_i + 60 }
  let(:day_end) { Time.utc(2026, 1, 15, 23, 59, 59).to_i }
  let(:later_day) { day_end + 1 }
  let(:key_deserializer) { Karafka::Deserializers::Key.new }
  let(:deserializers) do
    Karafka::Routing::Features::ConsumerGroups::Deserializers::Config.new(
      active: true,
      payload: Karafka::Deserializers::Payload.new,
      key: key_deserializer,
      headers: Karafka::Deserializers::Headers.new
    )
  end

  before do
    allow(Time).to receive(:now).and_return(now)

    allow(Karafka::Pro::ScheduledMessages::Dispatcher).to receive(:new).and_return(dispatcher)
    allow(dispatcher).to receive(:<<) { |message| dispatched << message }
    allow(dispatcher).to receive(:flush).and_yield([])

    allow(consumer).to receive_messages(
      topic: topic,
      partition: 1,
      mark_as_consumed: nil,
      seek: nil,
      eofed?: false
    )

    consumer.initialized
    # First run only seeks to the beginning
    consumer.tick
  end

  def schedule(offset, key, epoch)
    metadata = build(
      :messages_metadata,
      offset: offset,
      timestamp: now,
      raw_key: key,
      deserializers: deserializers,
      raw_headers: {
        "schedule_schema_version" => "1.0.0",
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => epoch
      }
    )

    build(:messages_message, metadata: metadata)
  end

  def tombstone(offset, key, epoch)
    schedule(offset, key, epoch).tap do |message|
      message.headers["schedule_source_type"] = "tombstone"
    end
  end

  def consume(*messages)
    allow(consumer).to receive(:messages).and_return(messages)
    consumer.consume
  end

  # Runs dispatch at the end of the day, when everything scheduled for it is due
  def dispatched_offsets
    allow(Time).to receive(:now).and_return(Time.at(day_end))
    consumer.tick
    dispatched.map(&:offset)
  end

  describe "#consume" do
    context "when a loaded schedule is moved to a later day" do
      before do
        consume(schedule(10, "key1", today), schedule(11, "key2", today))
        consumer.eofed
        consume(schedule(12, "key1", later_day))
      end

      it "expect to dispatch only the schedules that were not moved" do
        expect(dispatched_offsets).to eq([11])
      end

      it "expect to dispatch it when it is moved back to today" do
        consume(schedule(13, "key1", today))

        expect(dispatched_offsets).to eq([11, 13])
      end
    end

    context "when the deserialized key differs from the raw key" do
      let(:key_deserializer) { ->(metadata) { metadata.raw_key.dup.force_encoding("UTF-8") } }
      let(:raw_key) { "key-é".b }

      before do
        consume(schedule(10, raw_key, today), schedule(11, "key2", today))
        consumer.eofed
        consume(schedule(12, raw_key, later_day))
      end

      it "expect to dispatch only the schedules that were not moved" do
        expect(dispatched_offsets).to eq([11])
      end
    end

    context "when a schedule is moved to a later day before the loading is finished" do
      before do
        consume(schedule(10, "key1", today), schedule(11, "key1", later_day))
        consumer.eofed
      end

      it { expect(dispatched_offsets).to eq([]) }
    end

    context "when a schedule is moved from a later day to today" do
      before do
        consume(schedule(10, "key1", later_day), schedule(11, "key1", today))
        consumer.eofed
      end

      it { expect(dispatched_offsets).to eq([11]) }
    end

    context "when a schedule is moved to the last second of today" do
      before do
        consume(schedule(10, "key1", today))
        consumer.eofed
        consume(schedule(11, "key1", day_end))
      end

      it { expect(dispatched_offsets).to eq([11]) }
    end

    context "when an update is rejected because its epoch was already dispatched" do
      before do
        consume(schedule(10, "key1", today), tombstone(11, "key2", now.to_i))
        consumer.eofed
        # One hour of max epoch grace period and one second
        consume(schedule(12, "key1", now.to_i - 3_601))
      end

      it "expect to keep the loaded schedule" do
        expect(dispatched_offsets).to eq([10])
      end
    end
  end
end
