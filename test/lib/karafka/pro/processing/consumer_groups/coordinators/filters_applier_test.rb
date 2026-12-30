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
  let(:call_calls) { [] }

  let(:applier) { described_class.new(coordinator) }

  let(:coordinator) { build(:processing_coordinator_pro) }
  let(:first_message) { build(:messages_message) }
  let(:last_message) { build(:messages_message) }
  let(:messages) { [first_message, last_message] }

  before { coordinator.topic.filtering.stubs(:factories).returns(factories) }

  context "when initializing" do
    before { factory.stubs(:call).with { |*args| call_calls << args } }

    let(:factory) { ->(*) {} }
    let(:factories) { [factory] }

    it "expect factories to be called with topic and partition" do
      applier
      assert_equal [[coordinator.topic, coordinator.partition]], call_calls
    end
  end

  context "when factories are empty" do
    let(:factories) { [] }

    it do
      before = messages.dup
      applier.apply!(messages)

      assert_equal before, messages
    end

    it "expect not to be applied" do
      applier.apply!(messages)
      assert_same false, applier.applied?
    end

    it "expect not to have a cursor" do
      applier.apply!(messages)
      assert_nil applier.cursor
    end

    it "expect to have skip as an action" do
      applier.apply!(messages)
      assert_equal :skip, applier.action
    end

    it "expect not to have timeout" do
      applier.apply!(messages)
      assert_equal 0, applier.timeout
    end

    it "expect not to mark" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  context "when there are no messages" do
    let(:factories) { [->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(10, 10) }] }
    let(:messages) { [] }

    it do
      before = messages.dup
      applier.apply!(messages)

      assert_equal before, messages
    end

    it "expect not to be applied" do
      applier.apply!(messages)
      assert_same false, applier.applied?
    end

    it "expect not to have a cursor" do
      applier.apply!(messages)
      assert_nil applier.cursor
    end

    it "expect to have skip as an action" do
      applier.apply!(messages)
      assert_equal :skip, applier.action
    end

    it "expect not to have timeout" do
      applier.apply!(messages)
      assert_equal 0, applier.timeout
    end

    it "expect not to mark" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  context "when there are messages but no filtering happened" do
    let(:factories) { [->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(10, 10) }] }

    it do
      before = messages.dup
      applier.apply!(messages)

      assert_equal before, messages
    end

    it "expect not to be applied" do
      applier.apply!(messages)
      assert_same false, applier.applied?
    end

    it "expect not to have a cursor" do
      applier.apply!(messages)
      assert_nil applier.cursor
    end

    it "expect to have skip as an action" do
      applier.apply!(messages)
      assert_equal :skip, applier.action
    end

    it "expect not to have timeout" do
      applier.apply!(messages)
      assert_equal 0, applier.timeout
    end

    it "expect not to mark" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  context "when there are messages and filtering happened" do
    let(:factories) { [->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(0, 10) }] }

    it do
      before = messages.dup
      applier.apply!(messages)

      refute_equal before, messages
    end

    it "expect to be applied" do
      applier.apply!(messages)
      assert_same true, applier.applied?
    end

    it "expect to have a cursor" do
      applier.apply!(messages)
      assert_equal first_message, applier.cursor
    end

    it "expect to have pause as an action" do
      applier.apply!(messages)
      assert_equal :pause, applier.action
    end

    it "expect to have timeout" do
      applier.apply!(messages)
      refute_equal 0, applier.timeout
    end

    it "expect not to mark unless explicitly requested" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  context "when there are messages and multiple filters applied" do
    let(:factories) do
      [
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(0, 10) },
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(1, 0) }
      ]
    end

    it do
      before = messages.dup
      applier.apply!(messages)

      refute_equal before, messages
    end

    it "expect to be applied" do
      applier.apply!(messages)
      assert_same true, applier.applied?
    end

    it "expect to have a cursor" do
      applier.apply!(messages)
      assert_equal first_message, applier.cursor
    end

    it "expect to have pause as an action as the highest importance action" do
      applier.apply!(messages)
      assert_equal :pause, applier.action
    end

    it "expect to have timeout" do
      applier.apply!(messages)
      refute_equal 0, applier.timeout
    end

    it "expect not to mark unless explicitly requested" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  # Builds a filter double resolving to the given action. The applier depends on the `#pause?` /
  # `#seek?` predicates (not the raw `#action` symbol), so we derive them here to keep the doubles
  # in sync with a single action value.
  def filter_double(action:, timeout:)
    stub(
      apply!: nil,
      applied?: true,
      timeout: timeout,
      skip?: action == :skip,
      pause?: action == :pause,
      seek?: action == :seek
    ).responds_like_instance_of(Karafka::Pro::Processing::ConsumerGroups::Filters::Base)
  end

  context "when a pausing filter and a seeking 0-timeout filter both apply" do
    # The resolved action is :pause (a pausing filter has the highest priority), but the seeking
    # filter reports a 0 timeout. The combined timeout must come from the pausing filter only and
    # must not be collapsed to 0 by the seek filter's 0.
    let(:pausing) { filter_double(action: :pause, timeout: 5_000) }
    let(:seeking) { filter_double(action: :seek, timeout: 0) }

    let(:factories) { [->(*) { pausing }, ->(*) { seeking }] }

    before { applier.apply!(messages) }

    it "expect pause as the highest priority action" do
      assert_equal :pause, applier.action
    end

    it "expect the timeout to be the pausing filter's backoff, not collapsed to 0" do
      assert_equal 5_000, applier.timeout
    end
  end

  context "when several pausing filters and a seeking 0-timeout filter all apply" do
    # We pause for the shortest pausing backoff (the minimum), re-poll and re-apply, so the longer
    # filters pause again on the next cycle. The seek filter's 0 timeout must be ignored entirely.
    let(:short_pause) { filter_double(action: :pause, timeout: 2_000) }
    let(:long_pause) { filter_double(action: :pause, timeout: 5_000) }
    let(:seeking) { filter_double(action: :seek, timeout: 0) }

    let(:factories) { [->(*) { short_pause }, ->(*) { long_pause }, ->(*) { seeking }] }

    before { applier.apply!(messages) }

    it "expect the timeout to be the minimum pausing backoff, ignoring the seek 0" do
      assert_equal 2_000, applier.timeout
    end
  end

  context "when there are messages and multiple filters applied but none pauses" do
    let(:factories) do
      [
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(1, 10) },
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(1, 0) }
      ]
    end

    before do
      applier.apply!(messages)
      # Backoff so the first throttler goes beyond backoff time
      sleep(0.011)
    end

    it "expect to be applied" do
      assert_same true, applier.applied?
    end

    it "expect to have a cursor" do
      assert_equal last_message, applier.cursor
    end

    it "expect to have seek as an action as the highest importance action" do
      assert_equal :seek, applier.action
    end

    it "expect to have timeout" do
      assert_equal 0, applier.timeout
    end

    it "expect not to mark unless explicitly requested" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  context "when none of the filters has seek or pause" do
    let(:factories) do
      [
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(1, 10) },
        ->(*) { Karafka::Pro::Processing::ConsumerGroups::Filters::Throttler.new(1, 0) }
      ]
    end

    before do
      applier.instance_variable_get(:@filters).each do |filter|
        filter.stubs(:action).returns(:skip)
      end

      applier.apply!(messages)
    end

    it "expect to be applied" do
      assert_same true, applier.applied?
    end

    it "expect to have a cursor" do
      assert_equal last_message, applier.cursor
    end

    it "expect to have seek as an action as the highest importance action" do
      assert_equal :skip, applier.action
    end

    it "expect not to mark unless explicitly requested" do
      applier.apply!(messages)
      assert_same false, applier.mark_as_consumed?
    end

    it "expect to default to marking non-blockig" do
      assert_equal :mark_as_consumed, applier.marking_method
    end
  end

  {
    "throttle is declared before expire_in" => lambda do
      throttle(limit: 5, interval: 60_000)
      expire_in(60_000)
    end,
    "expire_in is declared before throttle" => lambda do
      expire_in(60_000)
      throttle(limit: 5, interval: 60_000)
    end
  }.each do |description, dsl|
    context "when #{description} and a backlog of expired messages arrives" do
      let(:routed_topic) { build(:routing_topic).tap { |topic| topic.instance_exec(&dsl) } }
      let(:factories) { routed_topic.filtering.factories }

      it "expect expired batches to skip and fresh messages to pass the throttle limit" do
        old = Time.now.utc - 3_600

        3.times do |batch_index|
          batch = Array.new(10) do |i|
            build(:messages_message, offset: batch_index * 10 + i, timestamp: old)
          end

          applier.apply!(batch)

          expect(batch).to be_empty
          expect(applier.action).to eq(:skip)
          expect(applier.cursor).to be_nil
        end

        fresh = Array.new(5) do |i|
          build(:messages_message, offset: 30 + i, timestamp: Time.now.utc)
        end

        applier.apply!(fresh)

        expect(fresh.map(&:offset)).to eq((30..34).to_a)
        expect(applier.action).to eq(:skip)
      end
    end
  end

  {
    "throttle is declared before delay_by" => lambda do
      throttle(limit: 5, interval: 60_000)
      delay_by(1_000)
    end,
    "delay_by is declared before throttle" => lambda do
      delay_by(1_000)
      throttle(limit: 5, interval: 60_000)
    end
  }.each do |description, dsl|
    context "when #{description} and all the messages are too young" do
      let(:routed_topic) { build(:routing_topic).tap { |topic| topic.instance_exec(&dsl) } }
      let(:factories) { routed_topic.filtering.factories }

      it "expect held messages to use the throttle limit only once, after the delay" do
        batch = Array.new(10) do |i|
          build(:messages_message, offset: i, timestamp: Time.now.utc)
        end

        applier.apply!(batch)

        expect(batch).to be_empty
        expect(applier.action).to eq(:pause)
        expect(applier.cursor.offset).to eq(0)

        refetched = Array.new(10) do |i|
          build(:messages_message, offset: i, timestamp: Time.now.utc - 2)
        end

        applier.apply!(refetched)

        expect(refetched.map(&:offset)).to eq((0..4).to_a)
        expect(applier.cursor.offset).to eq(5)
        expect(applier.action).to eq(:pause)
      end
    end
  end

  {
    "throttle is declared before required inline insights" => lambda do
      throttle(limit: 5, interval: 60_000)
      inline_insights(required: true)
    end,
    "required inline insights are declared before throttle" => lambda do
      inline_insights(required: true)
      throttle(limit: 5, interval: 60_000)
    end
  }.each do |description, dsl|
    context "when #{description} and the insights arrive only after the first batch" do
      let(:routed_topic) { build(:routing_topic).tap { |topic| topic.instance_exec(&dsl) } }
      let(:factories) { routed_topic.filtering.factories }
      let(:tracker) { Karafka::Processing::ConsumerGroups::InlineInsights::Tracker }

      it "expect held messages to use the throttle limit only once, after the insights arrive" do
        allow(tracker).to receive(:find).and_return({})

        batch = Array.new(10) do |i|
          build(:messages_message, offset: i)
        end

        applier.apply!(batch)

        expect(batch).to be_empty
        expect(applier.action).to eq(:pause)
        expect(applier.cursor.offset).to eq(0)

        allow(tracker).to receive(:find).and_return(rand => rand)

        refetched = Array.new(10) do |i|
          build(:messages_message, offset: i)
        end

        applier.apply!(refetched)

        expect(refetched.map(&:offset)).to eq((0..4).to_a)
        expect(applier.cursor.offset).to eq(5)
        expect(applier.action).to eq(:pause)
      end
    end
  end

  {
    "throttle is declared before expire_in and delay_by" => lambda do
      throttle(limit: 1, interval: 60_000)
      expire_in(60_000)
      delay_by(1_000)
    end,
    "expire_in and delay_by are declared before throttle" => lambda do
      delay_by(1_000)
      expire_in(60_000)
      throttle(limit: 1, interval: 60_000)
    end
  }.each do |description, dsl|
    context "when #{description} and a batch mixes expired, ready and too young messages" do
      let(:routed_topic) { build(:routing_topic).tap { |topic| topic.instance_exec(&dsl) } }
      let(:factories) { routed_topic.filtering.factories }

      it "expect only the ready message to pass and the too young one to set the cursor" do
        batch = [
          build(:messages_message, offset: 0, timestamp: Time.now.utc - 3_600),
          build(:messages_message, offset: 1, timestamp: Time.now.utc - 2),
          build(:messages_message, offset: 2, timestamp: Time.now.utc)
        ]

        applier.apply!(batch)

        expect(batch.map(&:offset)).to eq([1])
        expect(applier.cursor.offset).to eq(2)
        expect(applier.action).to eq(:pause)
      end
    end
  end
end
