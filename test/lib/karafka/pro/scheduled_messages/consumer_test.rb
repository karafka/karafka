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
  let(:consumer) { described_class.new }

  let(:topic) { stub(name: "schedules").responds_like_instance_of(Karafka::Routing::Topic) }
  let(:dispatcher) { stub(state: nil).responds_like_instance_of(Karafka::Pro::ScheduledMessages::Dispatcher) }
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
    Time.stubs(:now).returns(now)

    Karafka::Pro::ScheduledMessages::Dispatcher.stubs(:new).returns(dispatcher)
    dispatcher.stubs(:<<).with { |message| dispatched << message }
    dispatcher.stubs(:flush).yields([], [])
    dispatcher.stubs(:evict)

    consumer.stubs(:topic).returns(topic)
    consumer.stubs(:partition).returns(1)
    consumer.stubs(:mark_as_consumed).returns(nil)
    consumer.stubs(:seek).returns(nil)
    consumer.stubs(:eofed?).returns(false)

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
    consumer.stubs(:messages).returns(messages)
    consumer.consume
  end

  # Runs dispatch at the end of the day, when everything scheduled for it is due
  def dispatched_offsets
    Time.stubs(:now).returns(Time.at(day_end))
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
        assert_equal [11], dispatched_offsets
      end

      it "expect to dispatch it when it is moved back to today" do
        consume(schedule(13, "key1", today))

        assert_equal [11, 13], dispatched_offsets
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
        assert_equal [11], dispatched_offsets
      end
    end

    context "when a schedule is moved to a later day before the loading is finished" do
      before do
        consume(schedule(10, "key1", today), schedule(11, "key1", later_day))
        consumer.eofed
      end

      it { assert_equal [], dispatched_offsets }
    end

    context "when a schedule is moved from a later day to today" do
      before do
        consume(schedule(10, "key1", later_day), schedule(11, "key1", today))
        consumer.eofed
      end

      it { assert_equal [11], dispatched_offsets }
    end

    context "when a schedule is moved to the last second of today" do
      before do
        consume(schedule(10, "key1", today))
        consumer.eofed
        consume(schedule(11, "key1", day_end))
      end

      it { assert_equal [11], dispatched_offsets }
    end

    context "when an update is rejected because its epoch was already dispatched" do
      before do
        consume(schedule(10, "key1", today), tombstone(11, "key2", now.to_i))
        consumer.eofed
        # One hour of max epoch grace period and one second
        consume(schedule(12, "key1", now.to_i - 3_601))
      end

      it "expect to keep the loaded schedule" do
        assert_equal [10], dispatched_offsets
      end
    end
  end

  describe "#tick" do
    it "expect the first tick of a new assignment to reload from the earliest offset" do
      fresh = Karafka::Pro::ScheduledMessages::Consumer.new
      fresh.stubs(:topic).returns(topic)
      fresh.stubs(:partition).returns(1)
      fresh.stubs(:mark_as_consumed).returns(nil)
      fresh.stubs(:eofed?).returns(false)
      fresh.initialized
      # Without a fresh state the first tick would resume from the committed offset and a
      # schedule that failed to dispatch before the restart would never be re-loaded
      fresh.expects(:seek).with(:earliest).once
      fresh.tick
    end

    context "when the dispatcher reports delivery failures" do
      let(:error) { StandardError.new("delivery failed") }
      let(:instrument_calls) { [] }
      let(:state_calls) { [] }

      before do
        # Zero interval so the state report of this tick is observable
        Karafka::App.config.internal.stubs(:tick_interval).returns(0)
        consumer.initialized
        consumer.tick
        consume(schedule(10, "key1", today))
        consumer.eofed

        Karafka.monitor.stubs(:instrument).with { |*args| instrument_calls << args }
        dispatcher.stubs(:state).with { |*args| state_calls << args }
      end

      it "expect to instrument each error, not raise and still report state" do
        dispatcher.stubs(:flush).yields([], [error])

        Time.stubs(:now).returns(Time.at(day_end))
        consumer.tick

        assert_equal(
          [["error.occurred", { error: error, caller: consumer, type: "consumer.tick.error" }]],
          instrument_calls
        )
        assert_equal 1, state_calls.size
      end
    end

    context "when the flush confirms dispatched keys" do
      before do
        consume(schedule(10, "key1", today))
        consumer.eofed
      end

      it "expect to evict the confirmed keys and not dispatch them again" do
        dispatcher.stubs(:flush).yields(["key1"], [])

        Time.stubs(:now).returns(Time.at(day_end))
        consumer.tick
        consumer.tick

        assert_equal [10], dispatched.map(&:offset)
      end
    end

    context "when the day reloads" do
      before do
        consume(schedule(10, "key1", today))
        consumer.eofed
      end

      it "expect to keep the dispatcher built at initialization" do
        builds = []
        Karafka::Pro::ScheduledMessages::Dispatcher.stubs(:new).with { |*args| builds << args }

        Time.stubs(:now).returns(Time.at(day_end + 1))
        consumer.tick

        assert_empty builds
      end
    end

    context "when the day reloads after later schedules were dispatched" do
      let(:old) { now.to_i - 7_200 }
      let(:loaded) { [] }

      # Reads the topic again on the next day and returns the keys loaded for it
      def reload(*messages)
        Time.stubs(:now).returns(Time.at(day_end + 1))
        consumer.tick
        dispatcher.stubs(:evict).with { |buffer| buffer.for_dispatch { |message| loaded << message.key } }
        consume(*messages)
        consumer.eofed
        loaded.uniq
      end

      it "expect not to load the already dispatched schedules" do
        consume(schedule(10, "key1", old), tombstone(11, "key1", old), tombstone(12, "key2", now.to_i))
        consumer.eofed

        # Without the tombstone of key1, as the schedule must be skipped before it is read
        assert_equal [], reload(schedule(10, "key1", old))
      end

      it "expect not to load them when a recent schedule still waits for its dispatch" do
        consume(schedule(10, "key1", old), tombstone(11, "key1", old))
        consume(schedule(12, "key2", now.to_i), tombstone(13, "key3", now.to_i))
        consumer.eofed

        assert_equal %w[key2], reload(schedule(10, "key1", old), schedule(12, "key2", now.to_i))
      end

      it "expect to load a schedule that still waits for its dispatch" do
        consume(schedule(10, "key1", old), tombstone(12, "key2", now.to_i))
        consumer.eofed

        assert_equal %w[key1], reload(schedule(10, "key1", old))
      end
    end
  end

  describe "#eofed" do
    it "expect to evict from the dispatcher once the day is loaded" do
      evicted = []
      dispatcher.stubs(:evict).with { |buffer| evicted << buffer }

      consume(schedule(10, "key1", today))
      consumer.eofed

      assert_equal 1, evicted.size
      assert_instance_of Karafka::Pro::ScheduledMessages::DailyBuffer, evicted.first
    end
  end
end
