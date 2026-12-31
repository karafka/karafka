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
  let(:tracker) { Karafka::Pro::Instrumentation::PerformanceTracker.instance }

  let(:m_class) { Karafka::Messages::Messages }
  let(:c_class) { Karafka::BaseConsumer }

  describe "#processing_time_p95 and #on_consumer_consumed" do
    let(:group_id) { SecureRandom.hex(6) }
    let(:p95) { tracker.processing_time_p95(group_id, topic, partition) }
    let(:event) { Karafka::Core::Monitoring::Event.new(rand.to_s, payload) }
    let(:sub_group) { stub(id: group_id).responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }
    let(:c_topic) { stub(subscription_group: sub_group).responds_like_instance_of(Karafka::Routing::Topic) }

    context "when given topic does not exist" do
      let(:topic) { SecureRandom.hex(6) }
      let(:partition) { 0 }

      it { assert_equal 0, p95 }
    end

    context "when topic exists but not the partition" do
      # Minitest reserves `message` and `metadata`
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 12).responds_like_instance_of(m_class) }
      let(:payload) do
        { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 200 }
      end
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 1 }

      before { tracker.on_consumer_consumed(event) }

      it { assert_equal 0, p95 }
    end

    context "when topic and partition exist" do
      context "when there is only one value" do
        let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
        let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
        let(:payload) do
          { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 20 }
        end
        let(:topic) { consumed_message.metadata.topic }
        let(:partition) { 0 }

        before { tracker.on_consumer_consumed(event) }

        it { assert_equal 20, p95 }
      end

      context "when there are more values for a give partition" do
        let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
        let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
        let(:payload) do
          { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 20 }
        end
        let(:topic) { consumed_message.metadata.topic }
        let(:partition) { 0 }

        before do
          100.times do |i|
            payload[:time] = i % 10
            tracker.on_consumer_consumed(event)
          end
        end

        it { assert_equal 9, p95 }
      end
    end

    context "when samples tie around the p95 position" do
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
      let(:payload) do
        { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 0 }
      end
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 0 }

      before do
        [19, 1, 18, 2, 17, 3, 16, 4, 15, 5, 14, 6, 13, 7, 12, 8, 11, 9, 10, 19].each do |time|
          payload[:time] = time
          tracker.on_consumer_consumed(event)
        end
      end

      it { assert_same 19.0, p95 }
    end

    context "when Integer and Float samples tie numerically" do
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
      let(:payload) do
        { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 0 }
      end
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 0 }

      before do
        times = [1.0, 1, 2.0, 2, 3.0, 3, 4.0, 4, 5.0, 5, 6.0, 6, 7.0, 7, 8.0, 8, 9.0, 9, 10.0, 10]

        times.each do |time|
          payload[:time] = time
          tracker.on_consumer_consumed(event)
        end
      end

      it { assert_same 10.0, p95 }
    end

    context "when the sample leaving the full window is the smallest one" do
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
      let(:payload) do
        { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 0 }
      end
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 0 }

      before do
        # The p95 stays on the 1000.0 plateau only when the oldest sample is the one that
        # leaves the window; deleting the maximum instead drops it to ~50.95
        times = [0.5] + [1.0] * 188 + [1000.0] * 11 + [1.0]

        times.each do |time|
          payload[:time] = time
          tracker.on_consumer_consumed(event)
        end
      end

      it { assert_same 1000.0, p95 }
    end

    context "when the sample leaving the full window is the largest one" do
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
      let(:payload) do
        { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 0 }
      end
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 0 }

      before do
        # The p95 interpolates between the ones and the thousands that remain, so it moves when
        # the wrong element or the wrong count leaves the window
        times = [1000.0] * 11 + [1.0] * 189 + [1.0]

        times.each do |time|
          payload[:time] = time
          tracker.on_consumer_consumed(event)
        end
      end

      it { assert_same 50.949999999982964, p95 }
    end

    context "when two subscription groups consume the same topic partition" do
      let(:other_group_id) { SecureRandom.hex(6) }
      let(:other_sub_group) do
        stub(id: other_group_id).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
      end
      let(:other_topic) { stub(subscription_group: other_sub_group).responds_like_instance_of(Karafka::Routing::Topic) }
      let(:consumed_message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { stub(metadata: consumed_message.metadata, size: 1).responds_like_instance_of(m_class) }
      let(:topic) { consumed_message.metadata.topic }
      let(:partition) { 0 }

      before do
        consumed = lambda do |c_topic_double, time|
          payload = { caller: stub(messages: messages, topic: c_topic_double).responds_like_instance_of(c_class), time: time }
          tracker.on_consumer_consumed(Karafka::Core::Monitoring::Event.new(rand.to_s, payload))
        end

        consumed.call(c_topic, 10)
        consumed.call(other_topic, 50)
      end

      it "keeps independent samples per subscription group" do
        assert_equal 10, tracker.processing_time_p95(group_id, topic, partition)
        assert_equal 50, tracker.processing_time_p95(other_group_id, topic, partition)
      end
    end
  end

  describe "#on_rebalance_partitions_revoked" do
    let(:group_id) { SecureRandom.hex(6) }

    # Records a single sample of cost 20 for the given group/topic/partition. With one sample the
    # public p95 reports that value, so it doubles as a "tracked?" probe: 20 when tracked, 0 once
    # evicted (or never tracked).
    def consume(group_id, topic, partition)
      metadata = build(:messages_metadata, topic: topic, partition: partition)
      message = build(:messages_message, metadata: metadata)
      messages = stub(metadata: message.metadata, size: 1).responds_like_instance_of(m_class)
      sub_group = stub(id: group_id).responds_like_instance_of(Karafka::Routing::SubscriptionGroup)
      c_topic = stub(subscription_group: sub_group).responds_like_instance_of(Karafka::Routing::Topic)
      payload = { caller: stub(messages: messages, topic: c_topic).responds_like_instance_of(c_class), time: 20 }
      tracker.on_consumer_consumed(Karafka::Core::Monitoring::Event.new(rand.to_s, payload))
    end

    def revoke(group_id, topic, *partition_ids)
      tpl = Rdkafka::Consumer::TopicPartitionList.new
      tpl.add_topic(topic, partition_ids)
      tracker.on_rebalance_partitions_revoked(
        Karafka::Core::Monitoring::Event.new(
          rand.to_s,
          { subscription_group_id: group_id, tpl: tpl }
        )
      )
    end

    context "when the revoked partition was the only one tracked for its topic" do
      let(:topic) { SecureRandom.hex(6) }

      before { consume(group_id, topic, 0) }

      it "drops the recorded samples" do
        assert_equal 20, tracker.processing_time_p95(group_id, topic, 0)
        revoke(group_id, topic, 0)
        assert_equal 0, tracker.processing_time_p95(group_id, topic, 0)
      end
    end

    context "when the topic still has other tracked partitions" do
      let(:topic) { SecureRandom.hex(6) }

      before do
        consume(group_id, topic, 0)
        consume(group_id, topic, 1)
      end

      it "evicts only the revoked partition and keeps the rest" do
        revoke(group_id, topic, 0)
        assert_equal 0, tracker.processing_time_p95(group_id, topic, 0)
        assert_equal 20, tracker.processing_time_p95(group_id, topic, 1)
      end
    end

    context "when the revoked group was never tracked" do
      let(:other_group_id) { SecureRandom.hex(6) }
      let(:topic) { SecureRandom.hex(6) }

      before { consume(group_id, topic, 0) }

      it "is a no-op that leaves tracked groups intact" do
        revoke(other_group_id, topic, 0)
        assert_equal 20, tracker.processing_time_p95(group_id, topic, 0)
      end
    end

    context "when another subscription group consumes the same topic partition" do
      let(:other_group_id) { SecureRandom.hex(6) }
      let(:topic) { SecureRandom.hex(6) }

      before do
        consume(group_id, topic, 0)
        consume(other_group_id, topic, 0)
      end

      it "evicts only the revoked group and leaves the other group untouched" do
        revoke(group_id, topic, 0)
        assert_equal 0, tracker.processing_time_p95(group_id, topic, 0)
        assert_equal 20, tracker.processing_time_p95(other_group_id, topic, 0)
      end
    end
  end

  describe "concurrent access" do
    let(:group_id) { SecureRandom.hex(6) }
    let(:topic) { SecureRandom.hex(6) }
    let(:message_metadata) { build(:messages_metadata, topic: topic, partition: 0) }
    # Structs instead of stubs, as Mocha does not support calls from many threads at once
    let(:messages) { Struct.new(:metadata, :size).new(message_metadata, 1) }
    let(:sub_group) { Struct.new(:id).new(group_id) }
    let(:c_topic) { Struct.new(:subscription_group).new(sub_group) }
    let(:consumer) { Struct.new(:messages, :topic).new(messages, c_topic) }
    let(:errors) { Queue.new }

    context "when virtual partitions workers write one partition while it is read" do
      before do
        # Read before the threads start: `let` is not thread safe in Minitest
        [tracker, consumer, group_id, topic, errors]

        writers = Array.new(8) do
          Thread.new do
            5_000.times do |i|
              event = Karafka::Core::Monitoring::Event.new(
                "consumer.consumed",
                { caller: consumer, time: i + 1 }
              )
              tracker.on_consumer_consumed(event)
            rescue => e
              errors << e
            end
          end
        end

        reader = Thread.new do
          while writers.any?(&:alive?)
            begin
              tracker.processing_time_p95(group_id, topic, 0)
            rescue => e
              errors << e
            end
          end
        end

        writers.each(&:join)
        reader.join
      end

      it "keeps the samples consistent and readable" do
        assert_equal 0, errors.size
        assert_kind_of Numeric, tracker.processing_time_p95(group_id, topic, 0)
      end

      it "keeps only the last 200 samples" do
        200.times do
          tracker.on_consumer_consumed(
            Karafka::Core::Monitoring::Event.new(
              "consumer.consumed",
              { caller: consumer, time: 1 }
            )
          )
        end

        assert_equal 1, tracker.processing_time_p95(group_id, topic, 0)
      end
    end

    context "when another thread calls a locked method from inside one" do
      let(:group_id) { Object.new }
      let(:probes) { [] }

      let(:status_of_started) do
        lambda do |&probe|
          thread = Thread.new(&probe)
          probes << thread
          200.times do
            break if thread.stop?

            sleep(0.01)
          end
          thread.status
        end
      end

      let(:consume) do
        locked_tracker = tracker
        event = Karafka::Core::Monitoring::Event.new(
          "consumer.consumed",
          { caller: consumer, time: 10 }
        )

        -> { locked_tracker.on_consumer_consumed(event) }
      end

      before { 2.times { consume.call } }

      after { probes.each(&:join) }

      it "blocks readers while samples are written" do
        status = nil
        read = -> { tracker.processing_time_p95(group_id, topic, 0) }
        sized = stub(metadata: message_metadata).responds_like_instance_of(m_class)
        start = status_of_started
        sized.define_singleton_method(:size) do
          status ||= start.call(&read)
          1
        end
        writer = stub(messages: sized, topic: c_topic).responds_like_instance_of(c_class)

        tracker.on_consumer_consumed(
          Karafka::Core::Monitoring::Event.new(
            "consumer.consumed",
            { caller: writer, time: 10 }
          )
        )

        assert_equal "sleep", status
      end

      it "blocks writers while samples are read" do
        status = nil
        write = consume
        start = status_of_started
        armed = true
        # The samples lookup hashes the group id inside the lock
        group_id.define_singleton_method(:hash) do
          if armed
            armed = false
            status = start.call(&write)
          end

          super()
        end

        tracker.processing_time_p95(group_id, topic, 0)

        assert_equal "sleep", status
      end

      it "blocks writers while samples are evicted" do
        status = nil
        tpl = stub.responds_like_instance_of(Rdkafka::Consumer::TopicPartitionList)
        start = status_of_started
        write = consume
        tpl.define_singleton_method(:to_h) do
          status ||= start.call(&write)
          {}
        end

        tracker.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            { subscription_group_id: group_id, tpl: tpl }
          )
        )

        assert_equal "sleep", status
      end
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(tracker) }
  end
end
