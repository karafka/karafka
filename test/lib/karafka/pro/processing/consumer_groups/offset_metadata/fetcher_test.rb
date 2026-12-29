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
  let(:committed_calls) { [] }

  let(:fetcher) { described_class }

  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:topic) { build(:routing_topic) }
  # Structs instead of stubs, as Mocha does not support calls from many threads at once
  let(:client_class) { Struct.new(:subscription_group, :assignment) }

  before do
    client.stubs(:subscription_group).returns(topic.subscription_group)
    fetcher.register(client)
  end

  describe "#find" do
    context "when looking for a topic that is no longer ours and not cached" do
      before { client.stubs(:assignment).returns({}) }

      it { assert_same false, fetcher.find(topic, 0) }
    end

    context "when looking for a topic partition that is no longer ours and not cached" do
      before { client.stubs(:assignment).returns({ topic.name => [] }) }

      it { assert_same false, fetcher.find(topic, 0) }
    end

    context "when looking for a topic partition that is ours" do
      before do
        client.stubs(:assignment).returns({ topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] })
        client
          .stubs(:committed)
          .with { |*args| committed_calls << args }
          .returns(topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")])
      end

      it { assert_equal "test", fetcher.find(topic, 0) }
    end

    context "when we received data, cached and cleared" do
      before do
        client.stubs(:assignment).returns({ topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] }, { topic.name => [] })

        client.stubs(:committed).with { |*args| committed_calls << args }.returns(topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")])
      end

      it do
        assert_equal "test", fetcher.find(topic, 0)
        fetcher.clear(topic.subscription_group)
        assert_same false, fetcher.find(topic, 0)
      end
    end

    context "when another thread refreshes the cache" do
      let(:results) { [] }

      before do
        client.stubs(:assignment).returns(topic.name => [Rdkafka::Consumer::Partition.new(0, 0)])

        calls = committed_calls
        lookups = results
        find = -> { fetcher.find(topic, 0) }
        tpl = { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }

        client.define_singleton_method(:committed) do |*|
          calls << true

          if calls.size == 2
            thread = Thread.new(&find)
            100.times { thread.stop? ? break : sleep(0.01) }
            lookups << [thread, thread.status]
          end

          tpl
        end
      end

      it "reads the cache without waiting for the refresh" do
        assert_equal "test", fetcher.find(topic, 0)
        assert_equal "test", fetcher.find(topic, 0, cache: false)
        assert_equal [false], results.map(&:last)
        assert_equal ["test"], results.map { |thread, _| thread.value }
      end
    end

    context "when the cache was refreshed and then cleared" do
      before do
        client.stubs(:assignment).returns({ topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] })
        client
          .stubs(:committed)
          .with { |*args| committed_calls << args }
          .returns(topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")])
      end

      it "queries Kafka again" do
        fetcher.find(topic, 0)
        fetcher.find(topic, 0)
        fetcher.clear(topic.subscription_group)
        fetcher.find(topic, 0)

        assert_equal 2, committed_calls.size
      end
    end
  end

  describe "#register" do
    context "when many listener threads register at once" do
      let(:topics) { Array.new(50) { build(:routing_topic) } }
      let(:clients) do
        topics.map do |topic|
          client_class.new(topic.subscription_group, {})
        end
      end

      it "keeps every subscription group registered" do
        2_000.times do
          instance = Class.new(described_class).instance
          go = false

          threads = clients.each_slice(25).map do |slice|
            Thread.new do
              Thread.pass until go
              slice.each { |client| instance.register(client) }
            end
          end

          go = true
          threads.each(&:join)

          topics.each { |topic| instance.clear(topic.subscription_group) }

          assert_equal [false], topics.map { |topic| instance.find(topic, 0) }.uniq
        end
      end
    end

    context "when a subscription group registers again while its lock is held" do
      let(:statuses) { [] }

      before do
        client.stubs(:assignment).returns(topic.name => [Rdkafka::Consumer::Partition.new(0, 0)])

        register = -> { fetcher.register(client) }
        clear = -> { fetcher.clear(topic.subscription_group) }
        seen = statuses
        tpl = { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }

        client.define_singleton_method(:committed) do |*|
          register.call
          thread = Thread.new(&clear)
          100.times { thread.stop? ? break : sleep(0.01) }
          seen << [thread, thread.status]

          tpl
        end
      end

      it "keeps using the lock that is held" do
        assert_equal "test", fetcher.find(topic, 0)
        statuses.each { |thread, _| thread.join }
        assert_equal ["sleep"], statuses.map(&:last)
      end
    end
  end

  describe "#clear and #find from many threads at once" do
    # Minitest reserves `metadata`
    let(:message_metadata) { ["old"] }
    let(:topics) { Array.new(20) { build(:routing_topic) } }
    let(:clients) do
      topics.map do |topic|
        current = message_metadata

        client_class.new(
          topic.subscription_group,
          { topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] }
        ).tap do |client|
          client.define_singleton_method(:committed) do |*|
            { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, current.first)] }
          end
        end
      end
    end

    def in_parallel(topics)
      go = false

      threads = topics.map do |topic|
        Thread.new do
          Thread.pass until go
          yield(topic)
        end
      end

      go = true
      threads.each(&:join)
    end

    # Without a GVL (JRuby) unsynchronized cache publications of different subscription groups
    # can overwrite each other
    it "keeps every cleared subscription group cache empty" do
      1_000.times do
        instance = Class.new(described_class).instance
        clients.each { |client| instance.register(client) }
        message_metadata[0] = "old"
        topics.each { |topic| instance.find(topic, 0) }
        message_metadata[0] = "new"

        in_parallel(topics) { |topic| instance.clear(topic.subscription_group) }

        assert_equal ["new"], topics.map { |topic| instance.find(topic, 0) }.uniq
      end
    end

    it "keeps every refreshed subscription group cache" do
      1_000.times do
        instance = Class.new(described_class).instance
        clients.each { |client| instance.register(client) }
        message_metadata[0] = "old"

        in_parallel(topics) { |topic| instance.find(topic, 0) }

        message_metadata[0] = "new"

        assert_equal ["old"], topics.map { |topic| instance.find(topic, 0) }.uniq
      end
    end
  end
end
