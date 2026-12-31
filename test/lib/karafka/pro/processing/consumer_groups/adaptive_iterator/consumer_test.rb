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
  let(:consumer) do
    instance = working_class.new
    instance.coordinator = coordinator
    instance.client = client
    instance.singleton_class.include(Karafka::Pro::BaseConsumer)
    instance.singleton_class.include(Karafka::Pro::Processing::ConsumerGroups::Strategies::Default)
    instance.singleton_class.include(described_class)
    instance.producer = Karafka.producer
    instance.messages = messages
    instance
  end

  let(:adi_settings) { { active: true } }

  let(:tracker_class) { Karafka::Pro::Processing::ConsumerGroups::AdaptiveIterator::Tracker }

  let(:topic) do
    build(:routing_subscription_group).topics.first.tap do |topic|
      topic.adaptive_iterator(**adi_settings)
    end
  end

  let(:coordinator) { build(:processing_coordinator_pro, topic: topic, seek_offset: nil) }
  let(:marked) { [] }
  let(:seeks) { [] }
  let(:client) do
    stub(
      pause: true,
      assignment_lost?: false
    ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
  end

  let(:raw) do
    Array.new(5) { |index| build(:messages_message, topic: topic.name, offset: 100 + index) }
  end

  let(:messages) { Karafka::Messages::Builders::Messages.call(raw, topic, 0, Time.now) }

  let(:body) { ->(_consumer) {} }

  let(:working_class) do
    each_body = body

    ClassBuilder.inherit(Karafka::BaseConsumer) do
      attr_reader :seen

      define_method(:consume) do
        @seen = []
        each_body.call(self)
      end
    end
  end

  before do
    client
      .stubs(:mark_as_consumed)
      .with { |message, _| marked << [:async, message.offset] }
      .returns(true)
    client
      .stubs(:mark_as_consumed!)
      .with { |message, _| marked << [:sync, message.offset] }
      .returns(true)
    client.stubs(:seek).with { |message| seeks << message.offset }.returns(true)
    coordinator.start(messages)
    coordinator.increment(:consume)
  end

  def run_flow
    consumer.on_before_schedule_consume
    consumer.on_before_consume
    consumer.on_consume
    consumer.on_after_consume
  end

  describe "#each" do
    context "when the Cleaner clean: keyword is passed with the default clean_after_yielding" do
      let(:body) { ->(consumer) { consumer.each(clean: true) { |message| consumer.seen << message.offset } } }

      it "processes, cleans and marks every message without error" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event[:error] }

        run_flow

        assert_empty errors
        assert_equal [100, 101, 102, 103, 104], consumer.seen
        assert_equal [100, 101, 102, 103, 104].map { |offset| [:async, offset] }, marked
        assert_equal [true, true, true, true, true], raw.map(&:cleaned?)
      end
    end

    context "when the Cleaner clean: keyword is passed with clean_after_yielding disabled" do
      let(:adi_settings) { { active: true, clean_after_yielding: false } }
      let(:body) { ->(consumer) { consumer.each(clean: true) { |message| consumer.seen << message.offset } } }

      it "processes every message and cleans it through the forwarded keyword" do
        run_flow

        assert_equal [100, 101, 102, 103, 104], consumer.seen
        assert_equal [100, 101, 102, 103, 104].map { |offset| [:async, offset] }, marked
        assert_equal [true, true, true, true, true], raw.map(&:cleaned?)
      end
    end

    context "when no cleaning keyword is passed" do
      let(:body) { ->(consumer) { consumer.each { |message| consumer.seen << message.offset } } }

      it "processes every message and cleans it through clean_after_yielding" do
        run_flow

        assert_equal [100, 101, 102, 103, 104], consumer.seen
        assert_equal [100, 101, 102, 103, 104].map { |offset| [:async, offset] }, marked
        assert_equal [true, true, true, true, true], raw.map(&:cleaned?)
      end
    end

    context "when the partition is revoked mid-batch with the Cleaner clean: keyword" do
      let(:body) do
        lambda do |consumer|
          consumer.each(clean: true) do |message|
            consumer.seen << message.offset
            consumer.coordinator.revoke if message.offset == 101
          end
        end
      end

      it "stops at the revocation, marks only what preceded it and leaves the rest uncleaned" do
        run_flow

        assert_equal [100, 101], consumer.seen
        assert_equal [[:async, 100]], marked
        assert_equal [true, true, false, false, false], raw.map(&:cleaned?)
      end
    end

    context "when shutdown starts mid-batch with the Cleaner clean: keyword" do
      let(:body) do
        lambda do |consumer|
          consumer.each(clean: true) do |message|
            consumer.seen << message.offset
            Karafka::App.stubs(:done?).returns(true) if message.offset == 101
          end
        end
      end

      it "seeks back to the first unprocessed message and leaves it and the rest uncleaned" do
        run_flow

        assert_equal [100, 101], consumer.seen
        assert_equal [100, 101].map { |offset| [:async, offset] }, marked
        assert_equal [102], seeks
        assert_equal [true, true, false, false, false], raw.map(&:cleaned?)
      end
    end

    context "when the poll interval budget runs out mid-batch with the Cleaner clean: keyword" do
      let(:body) { ->(consumer) { consumer.each(clean: true) { |message| consumer.seen << message.offset } } }

      before do
        # The real Tracker, but with its time check driven by a counter instead of the clock: it
        # reports the budget as spent when the third message comes up, so the stop is the same on
        # a machine of any speed.
        tracker_class.define_singleton_method(:new) do |*args|
          checks = 0

          super(*args).tap do |tracker|
            tracker.define_singleton_method(:enough?) do
              checks += 1
              checks > 2
            end
          end
        end
      end

      after { tracker_class.singleton_class.remove_method(:new) }

      it "seeks back to the first unprocessed message and leaves it and the rest uncleaned" do
        run_flow

        assert_equal [100, 101], consumer.seen
        assert_equal [100, 101].map { |offset| [:async, offset] }, marked
        assert_equal [102], seeks
        assert_equal [true, true, false, false, false], raw.map(&:cleaned?)
      end
    end

    context "when the block raises mid-batch with the Cleaner clean: keyword" do
      let(:processing_error) { Class.new(StandardError) }

      let(:body) do
        error_class = processing_error

        lambda do |consumer|
          consumer.each(clean: true) do |message|
            consumer.seen << message.offset
            raise error_class, "boom" if message.offset == 102
          end
        end
      end

      it "leaves the failing message uncleaned and unmarked so a dead letter queue can take it" do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event[:error] }

        # `#on_consume` contains the error and reports it, so the flow carries on like the worker
        # would. What matters here is that the failing message was neither cleaned nor marked.
        run_flow

        assert_equal 1, errors.size
        assert_kind_of processing_error, errors.first
        assert_equal [100, 101, 102], consumer.seen
        assert_equal [100, 101].map { |offset| [:async, offset] }, marked
        assert_empty seeks
        assert_equal [true, true, false, false, false], raw.map(&:cleaned?)
      end
    end
  end
end
