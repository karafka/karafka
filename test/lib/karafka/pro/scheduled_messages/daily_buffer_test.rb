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
  let(:buffer) { described_class.new }

  # Minitest reserves `message`
  let(:scheduled_message) do
    build(
      :messages_message,
      raw_key: "message_key",
      raw_headers: {
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => epoch
      }
    )
  end

  let(:message2) do
    build(
      :messages_message,
      raw_key: "message_key2",
      raw_headers: {
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => epoch
      }
    )
  end

  let(:epoch) { Time.now.to_i }

  describe "#size" do
    context "when buffer is empty" do
      it "returns 0" do
        assert_equal 0, buffer.size
      end
    end

    context "when buffer has one message" do
      before { buffer << scheduled_message }

      it "returns 1" do
        assert_equal 1, buffer.size
      end
    end

    context "when buffer has multiple messages with different keys" do
      before do
        buffer << scheduled_message
        buffer << message2
      end

      it "returns the correct size" do
        assert_equal 2, buffer.size
      end
    end
  end

  describe "#<<" do
    context "when adding a message" do
      it "adds the message to the buffer" do
        buffer << scheduled_message
        assert_equal 1, buffer.size
      end
    end

    context "when adding a tombstone message" do
      before do
        scheduled_message.headers["schedule_source_type"] = "tombstone"
        buffer << scheduled_message
      end

      it "removes the message from the buffer" do
        assert_equal 0, buffer.size
      end
    end
  end

  describe "#for_dispatch" do
    context "when there are messages due for dispatch" do
      before { buffer << scheduled_message }

      it "yields messages that should be dispatched" do
        yielded = []
        buffer.for_dispatch { |*args| yielded << args }

        assert_equal [[scheduled_message]], yielded
      end
    end

    context "when there are messages not yet due for dispatch" do
      let(:future_epoch) { Time.now.to_i + 3_600 }

      before do
        scheduled_message.headers["schedule_target_epoch"] = future_epoch
        buffer << scheduled_message
      end

      it "does not yield any messages" do
        yielded = []
        buffer.for_dispatch { |*args| yielded << args }

        assert_equal [], yielded
      end
    end

    context "when multiple messages have the same epoch" do
      let(:past_epoch) { Time.now.to_i - 100 }

      let(:message1) do
        build(
          :messages_message,
          raw_key: "key1",
          offset: 100,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => past_epoch
          }
        )
      end

      let(:message2) do
        build(
          :messages_message,
          raw_key: "key2",
          offset: 50,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => past_epoch
          }
        )
      end

      let(:message3) do
        build(
          :messages_message,
          raw_key: "key3",
          offset: 150,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => past_epoch
          }
        )
      end

      before do
        buffer << message1
        buffer << message2
        buffer << message3
      end

      it "yields messages sorted by offset when epochs are the same" do
        dispatched = []
        buffer.for_dispatch { |msg| dispatched << msg }

        assert_equal [message2, message1, message3], dispatched
        assert_equal [50, 100, 150], dispatched.map(&:offset)
      end
    end

    context "when messages have different epochs and some have the same epoch" do
      let(:epoch1) { Time.now.to_i - 200 }
      let(:epoch2) { Time.now.to_i - 100 }

      let(:message1) do
        build(
          :messages_message,
          raw_key: "key1",
          offset: 100,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => epoch2
          }
        )
      end

      let(:message2) do
        build(
          :messages_message,
          raw_key: "key2",
          offset: 50,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => epoch2
          }
        )
      end

      let(:message3) do
        build(
          :messages_message,
          raw_key: "key3",
          offset: 75,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => epoch1
          }
        )
      end

      before do
        buffer << message1
        buffer << message2
        buffer << message3
      end

      it "yields messages sorted by epoch first, then by offset for same epoch" do
        dispatched = []
        buffer.for_dispatch { |msg| dispatched << msg }

        assert_equal [message3, message2, message1], dispatched
        assert_equal epoch1, dispatched[0].headers["schedule_target_epoch"]
        assert_equal epoch2, dispatched[1].headers["schedule_target_epoch"]
        assert_equal 50, dispatched[1].offset
        assert_equal epoch2, dispatched[2].headers["schedule_target_epoch"]
        assert_equal 100, dispatched[2].offset
      end
    end
  end

  describe "#delete" do
    context "when deleting an existing key" do
      before do
        buffer << scheduled_message
        buffer.delete("message_key")
      end

      it "removes the message from the buffer" do
        assert_equal 0, buffer.size
      end
    end

    context "when deleting a non-existing key" do
      before { buffer.delete("non_existing_key") }

      it "does not affect the buffer" do
        assert_equal 0, buffer.size
      end
    end
  end

  describe "#oldest_epoch" do
    it "expect nil when the buffer is empty" do
      assert_nil buffer.oldest_epoch
    end

    it "expect the lowest epoch of the buffered schedules" do
      { "key1" => 300, "key2" => 100, "key3" => 200 }.each do |key, target_epoch|
        buffer << build(
          :messages_message,
          raw_key: key,
          raw_headers: {
            "schedule_source_type" => "schedule",
            "schedule_target_epoch" => target_epoch
          }
        )
      end

      assert_equal 100, buffer.oldest_epoch
    end
  end
end
