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
  let(:pause_calls) { [] }
  let(:execute_calls) { [] }
  let(:mark_as_consumed_calls) { [] }

  let(:consumer) do
    described_class.new.tap do |instance|
      instance.client = client
      instance.coordinator = coordinator
      instance.producer = Karafka.producer
      instance.singleton_class.include(strategy)
    end
  end

  let(:client) { stub(pause: true).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:coordinator) { build(:processing_coordinator_pro, topic: topic) }
  let(:topic) { build(:routing_topic) }
  let(:messages) { Karafka::Messages::Messages.new([message1, message2], {}) }
  let(:message1) { build(:messages_message, raw_payload: payload1.to_json) }
  let(:message2) { build(:messages_message, raw_payload: payload2.to_json) }
  let(:payload1) { { "1" => "2" } }
  let(:payload2) { { "3" => "4" } }
  let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Aj::Mom }

  before do
    coordinator.start(messages)
    coordinator.increment(:consume)

    client.stubs(:assignment_lost?).returns(false)
  end

  it { assert_operator described_class, :<, Karafka::BaseConsumer }

  describe "#on_before_schedule_consume behaviour" do
    before { consumer.stubs(:pause).with { |*args| pause_calls << args } }

    context "when it is not a lrj" do
      it "expect not to pause" do
        consumer.on_before_schedule_consume

        assert_equal [], pause_calls
      end
    end

    context "when it is a lrj" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Aj::LrjMom }

      before do
        consumer.messages = messages
        topic.long_running_job true
      end

      it "expect to pause forever on our first message" do
        consumer.on_before_schedule_consume

        assert_equal [[:consecutive, 1_000_000_000_000, false]], pause_calls
      end
    end
  end

  describe "#consume" do
    context "when messages are available to the consumer and it is not a lrj" do
      before do
        consumer.messages = messages

        client.stubs(:mark_as_consumed).with { |*args| mark_as_consumed_calls << args }.returns(true)
        ActiveJob::Base.stubs(:execute).with { |*args| execute_calls << args }
      end

      it "expect to decode them and run active job executor" do
        consumer.consume

        assert_equal [[payload1], [payload2]], execute_calls
      end

      it "expect to mark as consumed on each message" do
        consumer.consume

        assert_equal [[messages.first, nil], [messages.last, nil]], mark_as_consumed_calls
      end
    end

    context "when messages are available to the consumer and it is virtual partition" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Aj::MomVp }

      let(:topic) do
        topic = build(:routing_topic)
        topic.virtual_partitions(partitioner: ->(_) {})
        topic
      end

      before do
        consumer.messages = messages

        coordinator.stubs(:revoked?).returns(false)
        client.stubs(:mark_as_consumed).with { |*args| mark_as_consumed_calls << args }

        ActiveJob::Base.stubs(:execute).with { |*args| execute_calls << args }
      end

      it "expect to decode them and run active job executor" do
        consumer.consume

        assert_equal [[payload1], [payload2]], execute_calls
      end

      it "expect to mark each message during consumption" do
        consumer.consume

        assert_equal 2, mark_as_consumed_calls.size
      end
    end

    context "when messages are available but partition got revoked prior to processing" do
      before do
        consumer.messages = messages
        consumer.coordinator.decrement(:consume)
        consumer.on_revoked

        client.stubs(:mark_as_consumed).with { |*args| mark_as_consumed_calls << args }.returns(true)
        ActiveJob::Base.stubs(:execute).with { |*args| execute_calls << args }
      end

      it "expect not to run anything" do
        consumer.consume

        assert_equal [], execute_calls
      end
    end
  end
end
