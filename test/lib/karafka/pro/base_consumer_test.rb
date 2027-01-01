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

describe Karafka::BaseConsumer do
  let(:client_pause_calls) { [] }
  let(:coordinator_pause_tracker_pause_calls) { [] }
  let(:consumer_mark_as_consumed_calls) { [] }
  let(:client_mark_as_consumed_calls) { [] }
  let(:expire_calls) { [] }
  let(:pause_tracker_pause_calls) { [] }
  let(:hold_calls) { [] }
  let(:mark_as_consumed_calls) { [] }
  let(:decrement_calls) { [] }

  let(:consumer) do
    instance = working_class.new
    instance.coordinator = coordinator
    instance.client = client
    instance.singleton_class.include Karafka::Pro::BaseConsumer
    instance.singleton_class.include Karafka::Pro::Processing::ConsumerGroups::PeriodicJob::Consumer
    instance.singleton_class.include(strategy)
    instance.producer = Karafka.producer
    instance
  end

  let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Default }
  let(:coordinator) { build(:processing_coordinator_pro, topic: topic, seek_offset: nil) }
  let(:client) { stub(seek: true).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:first_message) { stub(offset: offset, partition: 0).responds_like_instance_of(Karafka::Messages::Message) }
  let(:last_message) { stub(offset: offset, partition: 0).responds_like_instance_of(Karafka::Messages::Message) }
  let(:offset) { 123 }
  # The topic carries a subscription group so the globally-subscribed PerformanceTracker (which
  # scopes samples per subscription group) can read `topic.subscription_group.id` on consume
  let(:topic) { build(:routing_subscription_group).topics.first }

  let(:messages) do
    stub(
      first: first_message,
      last: last_message,
      size: 2,
      metadata: Karafka::Messages::BatchMetadata.new(
        topic: topic.name,
        partition: 0,
        processed_at: nil
      )
    ).responds_like_instance_of(Karafka::Messages::Messages)
  end

  let(:working_class) do
    ClassBuilder.inherit(described_class) do
      attr_reader :consumed

      attr_reader :handled_revoked

      def initialize
        super
        @consumed = false
      end

      def consume
        @consumed = true
      end

      def revoked
        @handled_revoked = true
      end
    end
  end

  before do
    coordinator.start(messages)
    coordinator.increment(:consume)

    client.stubs(:pause).with { |*args| client_pause_calls << args }.returns(true)
    client.stubs(:assignment_lost?).returns(false)
  end

  # Subscribes to the given event
  # @param event_name [String]
  # @return [Array] events, filled when they come
  def collect_events(event_name)
    events = []
    Karafka.monitor.subscribe(event_name) { |event| events << event }
    events
  end

  describe "#on_after_eofed" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }

    it "expect to run the strategy code" do
      calls = []
      consumer.stubs(:handle_after_eofed).with { |*args| calls << args }
      consumer.on_after_eofed

      assert_equal [[]], calls
    end
  end

  describe "#on_before_schedule_consume for non LRJ" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Default }

    it "expect not to pause the partition" do
      consumer.on_before_schedule_consume
      assert_equal [], client_pause_calls
    end
  end

  describe "#on_before_schedule_tick" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Default }

    it "expect to run handle_before_schedule_tick" do
      consumer.on_before_schedule_tick
    end
  end

  describe "#on_before_consume" do
    before do
      consumer.messages = messages
    end

    it "expect to assign time to messages metadata and freeze it" do
      consumer.on_before_consume
      assert_predicate consumer.messages.metadata, :frozen?
      refute_nil consumer.messages.metadata.processed_at
    end
  end

  describe "#on_consume and #on_after_consume for non LRJ" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Mom::Default }

    let(:consume_with_after) do
      lambda do
        consumer.on_before_schedule_consume
        consumer.on_before_consume
        consumer.on_consume
        consumer.on_after_consume
      end
    end

    before do
      consumer.coordinator = coordinator
      consumer.client = client
      consumer.messages = messages
      coordinator.pause_tracker.stubs(:pause).with { |*args| coordinator_pause_tracker_pause_calls << args }
    end

    context "when everything went ok on consume with manual offset management" do
      before { topic.manual_offset_management true }

      it { consume_with_after.call }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect to never run consumption marking" do
        consumer.stubs(:mark_as_consumed).with { |*args| consumer_mark_as_consumed_calls << args }
        consume_with_after.call
        assert_equal [], consumer_mark_as_consumed_calls
      end
    end

    context "when there was an error on consume with manual offset management" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def initialize
            super
            @consumed = false
          end

          def consume
            raise StandardError
          end
        end
      end

      it { consume_with_after.call }

      it "expect to pause based on the message offset" do
        consume_with_after.call

        assert_equal [[topic.name, first_message.partition, offset, 500]], client_pause_calls
      end

      it "expect to pause with time tracker" do
        consume_with_after.call
        assert_equal 1, coordinator_pause_tracker_pause_calls.size
      end

      it "expect to track this with an instrumentation" do
        events = collect_events("error.occurred")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.consume.error", events.first.payload[:type]
      end
    end

    context "when everything went ok on consume with automatic offset management" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }

      before do
        topic.manual_offset_management false
        client.stubs(:mark_as_consumed).with { |*args| client_mark_as_consumed_calls << args }
      end

      it { consumer.on_consume }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consumer.on_consume

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect to never run consumption marking" do
        consume_with_after.call
        assert_equal [[last_message, nil]], client_mark_as_consumed_calls
      end
    end

    context "when there was an error on consume with automatic offset management" do
      before { topic.manual_offset_management false }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def initialize
            super
            @consumed = false
          end

          def consume
            raise StandardError
          end
        end
      end

      it { consume_with_after.call }

      it "expect to pause based on the message offset" do
        consume_with_after.call

        assert_equal [[topic.name, first_message.partition, offset, 500]], client_pause_calls
      end

      it "expect to pause with time tracker" do
        consume_with_after.call
        assert_equal 1, coordinator_pause_tracker_pause_calls.size
      end

      it "expect to track this with an instrumentation" do
        events = collect_events("error.occurred")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.consume.error", events.first.payload[:type]
      end
    end
  end

  describe "#on_before_schedule_consume for LRJ" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }

    before do
      topic.long_running_job true
      consumer.messages = messages
    end

    it "expect not to pause the partition" do
      consumer.on_before_schedule_consume

      assert_equal [[topic.name, 0, nil, 1_000_000_000_000]], client_pause_calls
    end
  end

  describe "#on_consume and #on_after_consume for LRJ" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }

    let(:consume_with_after) do
      lambda do
        consumer.on_consume
        consumer.on_after_consume
      end
    end

    before do
      topic.long_running_job true
      consumer.coordinator = coordinator
      consumer.client = client
      consumer.messages = messages
      consumer.on_before_schedule_consume
      consumer.on_before_consume
      coordinator.pause_tracker.stubs(:pause).with { |*args| coordinator_pause_tracker_pause_calls << args }
    end

    context "when everything went ok on consume with manual offset management" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Mom }

      before { topic.manual_offset_management true }

      it { consume_with_after.call }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect to never run consumption marking" do
        consumer.stubs(:mark_as_consumed).with { |*args| consumer_mark_as_consumed_calls << args }
        consume_with_after.call
        assert_equal [], consumer_mark_as_consumed_calls
      end

      it "expect to expire the pause" do
        coordinator.pause_tracker.stubs(:expire).with { |*args| expire_calls << args }
        consume_with_after.call
        assert_equal 1, expire_calls.size
      end
    end

    context "when there was an error on consume with manual offset management" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Mom::Default }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def initialize
            super
            @consumed = false
          end

          def consume
            raise StandardError
          end
        end
      end

      it { consume_with_after.call }

      it "expect to pause based on the message offset" do
        consume_with_after.call

        assert_equal [[topic.name, first_message.partition, offset, 500]], client_pause_calls
      end

      it "expect to pause with time tracker" do
        consume_with_after.call
        assert_equal 1, coordinator_pause_tracker_pause_calls.size
      end

      it "expect to track this with an instrumentation" do
        events = collect_events("error.occurred")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.consume.error", events.first.payload[:type]
      end
    end

    context "when everything went ok on consume with automatic offset management" do
      before do
        topic.manual_offset_management false
        client.stubs(:mark_as_consumed).with { |*args| client_mark_as_consumed_calls << args }
      end

      it { consumer.on_consume }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.consumed")

        consumer.on_consume

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect to never run consumption marking" do
        consume_with_after.call
        assert_equal [[last_message, nil]], client_mark_as_consumed_calls
      end
    end

    context "when there was an error on consume with automatic offset management" do
      before { topic.manual_offset_management false }

      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          attr_reader :consumed

          def initialize
            super
            @consumed = false
          end

          def consume
            raise StandardError
          end
        end
      end

      it { consume_with_after.call }

      it "expect to pause based on the message offset" do
        consume_with_after.call

        # The error after it pauses the partition once more, with the offset and the backoff
        assert_equal(
          1,
          client_pause_calls.count([topic.name, first_message.partition, nil, 1_000_000_000_000])
        )
      end

      it "expect to pause with time tracker" do
        consume_with_after.call
        assert_equal 1, coordinator_pause_tracker_pause_calls.size
      end

      it "expect to track this with an instrumentation" do
        events = collect_events("error.occurred")

        consume_with_after.call

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.consume.error", events.first.payload[:type]
      end
    end
  end

  describe "#pause" do
    let(:pause_tracker) { coordinator.pause_tracker }
    let(:pause_args) { [100] }
    let(:pause_steps) { [] }
    let(:working_class) do
      args = pause_args

      ClassBuilder.inherit(described_class) do
        define_method(:consume) { pause(*args) }
      end
    end

    before do
      consumer.messages = messages
      client.stubs(:pause).with { |*args| pause_steps << [:client_pause, args] }.returns(true)
      pause_tracker.stubs(:pause).with do |*args|
        pause_steps << [:pause, args]
        pause_tracker_pause_calls << args
      end.returns(nil)
      pause_tracker.stubs(:hold).with do |*args|
        pause_steps << [:hold, args]
        hold_calls << args
      end.returns(nil)
    end

    context "when not LRJ" do
      before { consumer.on_consume }

      it "expect not to hold the tracker" do
        assert_equal [], hold_calls
        assert_equal [[]], pause_tracker_pause_calls
      end
    end

    context "when LRJ and we pause without providing the timeout" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }

      before do
        topic.long_running_job true
        consumer.on_consume
      end

      it "expect to hold the tracker until the client pause lands" do
        assert_equal(
          [[:hold, []], [:client_pause, [topic.name, 0, 100, 500]], [:pause, [500]]],
          pause_steps
        )
      end
    end

    context "when LRJ and we pause providing the timeout" do
      let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Lrj::Default }
      let(:pause_args) { [:consecutive, 2_000] }

      before do
        topic.long_running_job true
        consumer.on_consume
      end

      it "expect to pause the client and the tracker with provided timeout" do
        assert_equal [[topic.name, 0, nil, 2_000]], client_pause_calls
        assert_equal [[2_000]], pause_tracker_pause_calls
      end
    end
  end

  context "when revocation happens" do
    before { consumer.coordinator.decrement(:consume) }

    it "expect to run user code" do
      consumer.on_revoked
      assert_same true, consumer.handled_revoked
      assert_same true, consumer.send(:revoked?)
    end

    context "when something goes wrong on revoked" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def revoked
            raise StandardError
          end
        end
      end

      it { consumer.on_revoked }

      it "expect to run the error instrumentation" do
        events = collect_events("error.occurred")

        consumer.on_revoked

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.revoked.error", events.first.payload[:type]
      end
    end
  end

  describe "#mark_as_consumed" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        client.stubs(:mark_as_consumed).with { |*args| client_mark_as_consumed_calls << args }.returns(true)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message, nil]], client_mark_as_consumed_calls
      end

      it "expect to increase seek_offset" do
        assert_equal offset + 1, consumer.coordinator.seek_offset
      end
    end

    context "when marking as consumed failed" do
      before do
        client.stubs(:mark_as_consumed).with { |*args| client_mark_as_consumed_calls << args }.returns(false)

        consumer.send(:mark_as_consumed, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message, nil]], client_mark_as_consumed_calls
      end

      it "expect to not increase seek_offset" do
        assert_equal first_message.offset, consumer.coordinator.seek_offset
      end
    end
  end

  describe "#mark_as_consumed!" do
    before { consumer.client = client }

    context "when marking as consumed was successful" do
      before do
        client.stubs(:mark_as_consumed!).with { |*args| mark_as_consumed_calls << args }.returns(true)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message, nil]], mark_as_consumed_calls
      end

      it "expect to increase seek_offset" do
        assert_equal offset + 1, consumer.coordinator.seek_offset
      end
    end

    context "when marking as consumed failed" do
      before do
        client.stubs(:mark_as_consumed!).with { |*args| mark_as_consumed_calls << args }.returns(false)

        consumer.send(:mark_as_consumed!, last_message)
      end

      it "expect to proxy pass to client" do
        assert_equal [[last_message, nil]], mark_as_consumed_calls
      end

      it "expect to not increase seek_offset" do
        assert_equal first_message.offset, consumer.coordinator.seek_offset
      end
    end
  end

  describe "#on_tick" do
    before { coordinator.increment(:periodic) }

    context "when everything went ok on tick" do
      before do
        consumer.singleton_class.include(Karafka::Processing::ConsumerGroups::Strategies::Default)
        consumer.singleton_class.include(Karafka::Pro::Processing::ConsumerGroups::PeriodicJob::Consumer)
      end

      it { consumer.on_tick }

      it "expect to run proper instrumentation" do
        events = collect_events("consumer.tick")

        consumer.on_tick

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
      end

      it "expect not to run error instrumentation" do
        errors = collect_events("error.occurred")

        consumer.on_tick

        assert_empty errors
      end
    end

    context "when something goes wrong on tick" do
      let(:working_class) do
        ClassBuilder.inherit(described_class) do
          def tick
            raise StandardError
          end
        end
      end

      it { consumer.on_tick }

      it "expect to raise" do
        events = collect_events("error.occurred")

        consumer.on_tick

        assert_equal 1, events.size
        assert_equal consumer, events.first.payload[:caller]
        assert_kind_of StandardError, events.first.payload[:error]
        assert_equal "consumer.tick.error", events.first.payload[:type]
      end
    end
  end

  describe "#on_idle with filtering" do
    let(:strategy) { Karafka::Pro::Processing::ConsumerGroups::Strategies::Ftr::Default }

    before do
      calls = decrement_calls
      coordinator.define_singleton_method(:decrement) do |*args|
        calls << args
        super(*args)
      end
      coordinator.increment(:idle)
    end

    context "when the idle run went ok" do
      before { consumer.on_idle }

      it "expect to release the idle job" do
        assert_equal [[:idle]], decrement_calls
      end
    end

    context "when the idle run fails" do
      before do
        coordinator.filter.stubs(:timeout).raises(StandardError)
        consumer.on_idle
      end

      it "expect to release the idle job" do
        assert_equal [[:idle]], decrement_calls
      end
    end
  end

  describe "ownership result contracts" do
    let(:marking_message) { stub(offset: 200).responds_like_instance_of(Karafka::Messages::Message) }

    before do
      coordinator.seek_offset = 100
      Karafka.producer.stubs(:transactional?).returns(false)
    end

    %i[mark_as_consumed mark_as_consumed!].each do |method|
      describe "##{method}" do
        context "when the client marking fails due to ownership loss" do
          before do
            client.stubs(method).returns(false)
            client.stubs(:assignment_lost?).returns(true)
          end

          it "expect false (never the revocation status) and a revoked coordinator" do
            assert_same false, consumer.public_send(method, marking_message)
            assert_same true, coordinator.revoked?
          end

          it "expect not to advance the seek offset" do
            consumer.public_send(method, marking_message)

            assert_equal 100, consumer.seek_offset
          end
        end

        context "when the client marking succeeds" do
          before { client.stubs(method).returns(true) }

          it "expect true and an advanced seek offset" do
            assert_same true, consumer.public_send(method, marking_message)
            assert_equal 201, consumer.seek_offset
          end
        end
      end
    end
  end
end
