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
  before do
    Karafka::App.config.internal.routing.builder.draw do
      scheduled_messages(:proxy_topic)
    end
  end

  describe ".schedule" do
    let(:proxy) do
      described_class.schedule(message: scheduled_message, epoch: epoch, envelope: envelope)
    end

    let(:epoch) { Time.now.to_i }

    let(:envelope) do
      {
        topic: "proxy_topic",
        key: "unique-key"
      }
    end

    # Minitest reserves `message`
    let(:scheduled_message) do
      {
        topic: "target_topic",
        partition: 2,
        key: "test-key",
        partition_key: "pk",
        payload: "payload",
        headers: {
          "special" => "header"
        }
      }
    end

    context "when message is not valid" do
      before { scheduled_message.delete(:topic) }

      it { assert_raises(WaterDrop::Errors::MessageInvalidError) { proxy } }
    end

    context "when message is valid but envelope lacks" do
      let(:envelope) { { topic: "proxy_topic", partition: nil } }

      it { assert_raises(WaterDrop::Errors::MessageInvalidError) { proxy } }
    end

    context "when all valid" do
      it { assert_equal "proxy_topic", proxy[:topic] }
      it { assert_equal "payload", proxy[:payload] }
      it { assert_equal "unique-key", proxy[:key] }
      it { assert_equal "header", proxy[:headers]["special"] }
      it { assert_equal "1.0.0", proxy[:headers]["schedule_schema_version"] }
      it { assert_equal epoch.to_s, proxy[:headers]["schedule_target_epoch"] }
      it { assert_equal "schedule", proxy[:headers]["schedule_source_type"] }
      it { assert_equal "target_topic", proxy[:headers]["schedule_target_topic"] }
      it { assert_equal "2", proxy[:headers]["schedule_target_partition"] }
      it { assert_equal "test-key", proxy[:headers]["schedule_target_key"] }
      it { assert_equal "pk", proxy[:headers]["schedule_target_partition_key"] }
    end

    context "when envelope key is missing" do
      let(:uuid) { SecureRandom.uuid }

      before do
        envelope.delete(:key)
        SecureRandom.stubs(:uuid).returns(uuid)
      end

      it "expect to build a dynamic one" do
        assert_includes proxy[:key], "target_topic-#{uuid}"
      end

      context "when the message has a partition and the envelope has a partition key" do
        before do
          scheduled_message.delete(:partition_key)
          envelope[:partition_key] = "env"
        end

        it "expect to keep the envelope partition key" do
          assert_equal "env", proxy[:partition_key]
        end

        it "expect to keep the message partition in the target partition header" do
          assert_equal "2", proxy[:headers]["schedule_target_partition"]
        end
      end

      context "when the message has a partition and a partition key and the envelope has a partition key" do
        before { envelope[:partition_key] = "env" }

        it "expect to keep the envelope partition key" do
          assert_equal "env", proxy[:partition_key]
        end
      end

      context "when the message has a partition and a partition key and the envelope has none" do
        it "expect to use the message partition as the partition key" do
          assert_equal "2", proxy[:partition_key]
        end
      end

      context "when the message has only a partition key and the envelope has a partition key" do
        before do
          scheduled_message.delete(:partition)
          envelope[:partition_key] = "env"
        end

        it "expect to keep the envelope partition key" do
          assert_equal "env", proxy[:partition_key]
        end
      end

      context "when the message has only a partition key and the envelope has none" do
        before { scheduled_message.delete(:partition) }

        it "expect to use the message partition key" do
          assert_equal "pk", proxy[:partition_key]
        end
      end

      context "when the envelope partition key is nil and the message has a partition" do
        before do
          scheduled_message.delete(:partition_key)
          envelope[:partition_key] = nil
        end

        it "expect to use the message partition as the partition key" do
          assert_equal "2", proxy[:partition_key]
        end
      end

      context "when the envelope has a partition and the message has only a partition" do
        before do
          scheduled_message.delete(:partition_key)
          envelope[:partition] = 0
        end

        it "expect not to build a partition key" do
          refute proxy.key?(:partition_key)
        end
      end

      context "when the envelope partition key is empty and the message has a partition" do
        before { envelope[:partition_key] = "" }

        it { assert_raises(WaterDrop::Errors::MessageInvalidError) { proxy } }
      end

      context "when the envelope partition key is a symbol and the message has a partition" do
        before { envelope[:partition_key] = :sym }

        it { assert_raises(WaterDrop::Errors::MessageInvalidError) { proxy } }
      end

      context "when the envelope partition key is an integer and the message has a partition" do
        before { envelope[:partition_key] = 5 }

        it { assert_raises(WaterDrop::Errors::MessageInvalidError) { proxy } }
      end
    end

    context "when trying to dispatch in past" do
      let(:epoch) { Time.now.to_i - 100 }

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { proxy } }
    end

    context "when the envelope topic is the states topic" do
      let(:envelope) { { topic: "proxy_topic_states", key: "unique-key" } }

      it "raises with the states topic validation error" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) { proxy }

        assert_match(/the envelope topic must be the messages topic, not the states topic/, error.message)
      end
    end

    context "when envelope overrides headers with all the schedule headers" do
      let(:envelope) { { topic: "proxy_topic", headers: schedule_headers } }
      let(:schedule_headers) do
        {
          "schedule_schema_version" => "1.0.0",
          "schedule_target_epoch" => (epoch + 60).to_s,
          "schedule_source_type" => "schedule",
          "schedule_target_topic" => "target_topic"
        }
      end

      it { proxy }

      %w[
        schedule_schema_version
        schedule_target_epoch
        schedule_source_type
        schedule_target_topic
      ].each do |header|
        context "when #{header} is missing" do
          before { schedule_headers.delete(header) }

          it { assert_raises(Karafka::Errors::InvalidArgumentError) { proxy } }
        end
      end
    end
  end

  describe ".cancel" do
    let(:key) { "unique-key" }
    let(:envelope) do
      {
        topic: "proxy_topic",
        partition: 1
      }
    end

    let(:cancel_message) { described_class.cancel(key: key, envelope: envelope) }

    it "creates a message with the correct headers" do
      version = Karafka::Pro::ScheduledMessages::SCHEMA_VERSION
      assert_equal "cancel", cancel_message[:headers]["schedule_source_type"]
      assert_equal version, cancel_message[:headers]["schedule_schema_version"]
    end

    it "includes the correct key" do
      assert_equal key, cancel_message[:key]
    end

    it "has a nil payload" do
      assert_nil cancel_message[:payload]
    end

    context "when trying to cancel on a non-scheduled messages topic" do
      let(:envelope) do
        {
          topic: "random_topic",
          partition: 1
        }
      end

      it { assert_raises(Karafka::Errors::InvalidArgumentError) { cancel_message } }
    end

    context "when trying to cancel on the states topic" do
      let(:envelope) do
        {
          topic: "proxy_topic_states",
          partition: 1
        }
      end

      it "raises with the states topic validation error" do
        error = assert_raises(Karafka::Errors::InvalidArgumentError) { cancel_message }

        assert_match(/the envelope topic must be the messages topic, not the states topic/, error.message)
      end
    end
  end

  describe ".tombstone" do
    let(:scheduled_message) do
      stub(
        key: "unique-key",
        topic: "tombstone_topic",
        partition: 2,
        offset: 123,
        raw_headers: {
          "existing-header" => "value"
        }
      ).responds_like_instance_of(Karafka::Messages::Message)
    end

    let(:tombstone_message) { described_class.tombstone(message: scheduled_message) }

    it "creates a message with the correct headers" do
      version = Karafka::Pro::ScheduledMessages::SCHEMA_VERSION
      assert_equal "tombstone", tombstone_message[:headers]["schedule_source_type"]
      assert_equal version, tombstone_message[:headers]["schedule_schema_version"]
      assert_equal "123", tombstone_message[:headers]["schedule_source_offset"]
    end

    it "includes the correct key" do
      assert_equal "unique-key", tombstone_message[:key]
    end

    it "has a nil payload" do
      assert_nil tombstone_message[:payload]
    end

    it "includes the correct topic" do
      assert_equal "tombstone_topic", tombstone_message[:topic]
    end

    it "includes the correct partition" do
      assert_equal 2, tombstone_message[:partition]
    end

    it "includes existing headers" do
      assert_equal "value", tombstone_message[:headers]["existing-header"]
    end
  end
end
