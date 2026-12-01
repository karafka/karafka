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
  let(:tracker) { Karafka::Pro::Instrumentation::PerformanceTracker.instance }

  let(:m_class) { Karafka::Messages::Messages }
  let(:c_class) { Karafka::BaseConsumer }

  describe "#processing_time_p95 and #on_consumer_consumed" do
    let(:group_id) { SecureRandom.hex(6) }
    let(:p95) { tracker.processing_time_p95(group_id, topic, partition) }
    let(:event) { Karafka::Core::Monitoring::Event.new(rand.to_s, payload) }
    let(:sub_group) { instance_double(Karafka::Routing::SubscriptionGroup, id: group_id) }
    let(:c_topic) { instance_double(Karafka::Routing::Topic, subscription_group: sub_group) }

    context "when given topic does not exist" do
      let(:topic) { SecureRandom.hex(6) }
      let(:partition) { 0 }

      it { expect(p95).to eq(0) }
    end

    context "when topic exists but not the partition" do
      let(:message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { instance_double(m_class, metadata: message.metadata, size: 12) }
      let(:payload) do
        { caller: instance_double(c_class, messages: messages, topic: c_topic), time: 200 }
      end
      let(:topic) { message.metadata.topic }
      let(:partition) { 1 }

      before { tracker.on_consumer_consumed(event) }

      it { expect(p95).to eq(0) }
    end

    context "when topic and partition exist" do
      context "when there is only one value" do
        let(:message) { build(:messages_message, metadata: build(:messages_metadata)) }
        let(:messages) { instance_double(m_class, metadata: message.metadata, size: 1) }
        let(:payload) do
          { caller: instance_double(c_class, messages: messages, topic: c_topic), time: 20 }
        end
        let(:topic) { message.metadata.topic }
        let(:partition) { 0 }

        before { tracker.on_consumer_consumed(event) }

        it { expect(p95).to eq(20) }
      end

      context "when there are more values for a give partition" do
        let(:message) { build(:messages_message, metadata: build(:messages_metadata)) }
        let(:messages) { instance_double(m_class, metadata: message.metadata, size: 1) }
        let(:payload) do
          { caller: instance_double(c_class, messages: messages, topic: c_topic), time: 20 }
        end
        let(:topic) { message.metadata.topic }
        let(:partition) { 0 }

        before do
          100.times do |i|
            payload[:time] = i % 10
            tracker.on_consumer_consumed(event)
          end
        end

        it { expect(p95).to eq(9) }
      end
    end

    context "when two subscription groups consume the same topic partition" do
      let(:other_group_id) { SecureRandom.hex(6) }
      let(:other_sub_group) do
        instance_double(Karafka::Routing::SubscriptionGroup, id: other_group_id)
      end
      let(:other_topic) { instance_double(Karafka::Routing::Topic, subscription_group: other_sub_group) }
      let(:message) { build(:messages_message, metadata: build(:messages_metadata)) }
      let(:messages) { instance_double(m_class, metadata: message.metadata, size: 1) }
      let(:topic) { message.metadata.topic }
      let(:partition) { 0 }

      before do
        consumed = lambda do |c_topic_double, time|
          payload = { caller: instance_double(c_class, messages: messages, topic: c_topic_double), time: time }
          tracker.on_consumer_consumed(Karafka::Core::Monitoring::Event.new(rand.to_s, payload))
        end

        consumed.call(c_topic, 10)
        consumed.call(other_topic, 50)
      end

      it "keeps independent samples per subscription group" do
        expect(tracker.processing_time_p95(group_id, topic, partition)).to eq(10)
        expect(tracker.processing_time_p95(other_group_id, topic, partition)).to eq(50)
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
      messages = instance_double(m_class, metadata: message.metadata, size: 1)
      sub_group = instance_double(Karafka::Routing::SubscriptionGroup, id: group_id)
      c_topic = instance_double(Karafka::Routing::Topic, subscription_group: sub_group)
      payload = { caller: instance_double(c_class, messages: messages, topic: c_topic), time: 20 }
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
        expect(tracker.processing_time_p95(group_id, topic, 0)).to eq(20)
        revoke(group_id, topic, 0)
        expect(tracker.processing_time_p95(group_id, topic, 0)).to eq(0)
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
        expect(tracker.processing_time_p95(group_id, topic, 0)).to eq(0)
        expect(tracker.processing_time_p95(group_id, topic, 1)).to eq(20)
      end
    end

    context "when the revoked group was never tracked" do
      let(:other_group_id) { SecureRandom.hex(6) }
      let(:topic) { SecureRandom.hex(6) }

      before { consume(group_id, topic, 0) }

      it "is a no-op that leaves tracked groups intact" do
        expect { revoke(other_group_id, topic, 0) }.not_to raise_error
        expect(tracker.processing_time_p95(group_id, topic, 0)).to eq(20)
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
        expect(tracker.processing_time_p95(group_id, topic, 0)).to eq(0)
        expect(tracker.processing_time_p95(other_group_id, topic, 0)).to eq(20)
      end
    end
  end

  describe "concurrent access" do
    # A fresh instance, so the singleton used by other examples stays clean
    subject(:fresh_tracker) { described_class.send(:new) }

    let(:group_id) { SecureRandom.hex(6) }
    let(:topic) { SecureRandom.hex(6) }
    let(:metadata) { Struct.new(:topic, :partition).new(topic, 0) }
    let(:messages) { Struct.new(:metadata, :size).new(metadata, 1) }
    let(:c_topic) { Struct.new(:subscription_group).new(Struct.new(:id).new(group_id)) }
    let(:consumer) { Struct.new(:messages, :topic).new(messages, c_topic) }
    let(:errors) { Queue.new }

    context "when virtual partitions workers write one partition while it is read" do
      # Virtual partitions workers of one partition write the same samples array while the
      # listener reads it when scheduling
      before do
        writers = Array.new(8) do
          Thread.new do
            5_000.times do |i|
              event = Karafka::Core::Monitoring::Event.new("consumer.consumed",
                { caller: consumer, time: i + 1 })
              fresh_tracker.on_consumer_consumed(event)
            rescue => e
              errors << e
            end
          end
        end

        reader = Thread.new do
          while writers.any?(&:alive?)
            begin
              fresh_tracker.processing_time_p95(group_id, topic, 0)
            rescue => e
              errors << e
            end
          end
        end

        writers.each(&:join)
        reader.join
      end

      it "keeps the samples consistent and readable" do
        expect(errors.size).to eq(0)
        expect(fresh_tracker.processing_time_p95(group_id, topic, 0)).to be_a(Numeric)
        samples = fresh_tracker.instance_variable_get(:@processing_times)[group_id][topic][0]
        expect(samples.size).to eq(200)
        expect(samples).to all(be_a(Numeric))
      end
    end

    context "when another thread calls a locked method from inside one" do
      let(:probes) { [] }

      # Starts the probe in another thread and returns its status once it blocks or ends:
      # "sleep" only when the probe waits for the lock
      let(:probe_status) do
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
        tracker = fresh_tracker
        event = Karafka::Core::Monitoring::Event.new(
          "consumer.consumed", { caller: consumer, time: 10 }
        )

        -> { tracker.on_consumer_consumed(event) }
      end

      before { 2.times { consume.call } }

      after { probes.each(&:join) }

      it "blocks readers while samples are written" do
        status = nil
        probe = probe_status
        read = -> { fresh_tracker.processing_time_p95(group_id, topic, 0) }
        sized = Struct.new(:metadata).new(metadata)
        sized.define_singleton_method(:size) do
          status ||= probe.call(&read)
          1
        end

        fresh_tracker.on_consumer_consumed(
          Karafka::Core::Monitoring::Event.new(
            "consumer.consumed",
            { caller: Struct.new(:messages, :topic).new(sized, c_topic), time: 10 }
          )
        )

        expect(status).to eq("sleep")
      end

      it "blocks writers while samples are read" do
        status = nil
        probe = probe_status
        write = consume
        fresh_tracker.define_singleton_method(:percentile) do |*args|
          status ||= probe.call(&write)
          super(*args)
        end

        fresh_tracker.processing_time_p95(group_id, topic, 0)

        expect(status).to eq("sleep")
      end

      it "blocks writers while samples are evicted" do
        status = nil
        probe = probe_status
        write = consume
        tpl = Object.new
        tpl.define_singleton_method(:to_h) do
          status ||= probe.call(&write)
          {}
        end

        fresh_tracker.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            { subscription_group_id: group_id, tpl: tpl }
          )
        )

        expect(status).to eq("sleep")
      end
    end
  end

  describe "events mapping" do
    it { expect(NotificationsChecker.valid?(tracker)).to be(true) }
  end
end
