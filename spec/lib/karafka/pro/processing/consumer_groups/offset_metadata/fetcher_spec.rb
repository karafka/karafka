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
  subject(:fetcher) { described_class }

  let(:client) { instance_double(Karafka::Connection::ConsumerGroups::Client) }
  let(:topic) { build(:routing_topic) }

  before do
    allow(client).to receive(:subscription_group).and_return(topic.subscription_group)
    fetcher.register(client)
  end

  describe "#find" do
    context "when looking for a topic that is no longer ours and not cached" do
      before { allow(client).to receive(:assignment).and_return({}) }

      it { expect(fetcher.find(topic, 0)).to be(false) }
    end

    context "when looking for a topic partition that is no longer ours and not cached" do
      before { allow(client).to receive(:assignment).and_return({ topic.name => [] }) }

      it { expect(fetcher.find(topic, 0)).to be(false) }
    end

    context "when looking for a topic partition that is ours" do
      before do
        allow(client).to receive_messages(
          assignment: { topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] },
          committed: { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }
        )
      end

      it { expect(fetcher.find(topic, 0)).to eq("test") }
    end

    context "when we received data, cached and cleared" do
      before do
        allow(client)
          .to receive(:assignment)
          .and_return(
            { topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] },
            { topic.name => [] }
          )

        allow(client)
          .to receive(:committed)
          .and_return(topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")])
      end

      it do
        expect(fetcher.find(topic, 0)).to eq("test")
        fetcher.clear(topic.subscription_group)
        expect(fetcher.find(topic, 0)).to be(false)
      end
    end
  end

  describe "#register" do
    context "when many listener threads register at once" do
      let(:topics) { Array.new(50) { build(:routing_topic) } }
      let(:clients) do
        topics.map do |topic|
          instance_double(
            Karafka::Connection::ConsumerGroups::Client,
            subscription_group: topic.subscription_group,
            assignment: {}
          )
        end
      end

      # Without a GVL (JRuby) concurrent in-place Hash writes can lose entries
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

          expect(topics.map { |topic| instance.find(topic, 0) }).to all(be(false))
        end
      end
    end

    context "when a subscription group registers again while its lock is held" do
      let(:statuses) { [] }

      before do
        allow(client).to receive(:assignment)
          .and_return(topic.name => [Rdkafka::Consumer::Partition.new(0, 0)])

        allow(client).to receive(:committed) do
          fetcher.register(client)
          thread = Thread.new { fetcher.clear(topic.subscription_group) }
          100.times { thread.stop? ? break : sleep(0.01) }
          statuses << [thread, thread.status]

          { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }
        end
      end

      it "keeps using the lock that is held" do
        expect(fetcher.find(topic, 0)).to eq("test")
        statuses.each { |thread, _| thread.join }
        expect(statuses.map(&:last)).to eq(["sleep"])
      end
    end
  end

  describe "#clear and #find from many threads at once" do
    let(:metadata) { ["old"] }
    let(:topics) { Array.new(20) { build(:routing_topic) } }
    let(:clients) do
      topics.map do |topic|
        client = instance_double(
          Karafka::Connection::ConsumerGroups::Client,
          subscription_group: topic.subscription_group,
          assignment: { topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] }
        )

        allow(client).to receive(:committed) do
          { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, metadata.first)] }
        end

        client
      end
    end

    # Runs the block for each topic in its own thread, all released together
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
        metadata[0] = "old"
        topics.each { |topic| instance.find(topic, 0) }
        metadata[0] = "new"

        in_parallel(topics) { |topic| instance.clear(topic.subscription_group) }

        expect(topics.map { |topic| instance.find(topic, 0) }).to all(eq("new"))
      end
    end

    it "keeps every refreshed subscription group cache" do
      1_000.times do
        instance = Class.new(described_class).instance
        clients.each { |client| instance.register(client) }
        metadata[0] = "old"

        in_parallel(topics) { |topic| instance.find(topic, 0) }

        metadata[0] = "new"

        expect(topics.map { |topic| instance.find(topic, 0) }).to all(eq("old"))
      end
    end
  end

  describe "#find with cache" do
    context "when another thread refreshes the cache" do
      let(:results) { [] }
      let(:committed_calls) { [] }

      before do
        allow(client).to receive(:assignment)
          .and_return(topic.name => [Rdkafka::Consumer::Partition.new(0, 0)])

        allow(client).to receive(:committed) do
          committed_calls << true

          if committed_calls.size == 2
            thread = Thread.new { fetcher.find(topic, 0) }
            100.times { thread.stop? ? break : sleep(0.01) }
            results << [thread, thread.status]
          end

          { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }
        end
      end

      it "reads the cache without waiting for the refresh" do
        expect(fetcher.find(topic, 0)).to eq("test")
        expect(fetcher.find(topic, 0, cache: false)).to eq("test")
        expect(results.map(&:last)).to eq([false])
        expect(results.map { |thread, _| thread.value }).to eq(["test"])
      end
    end

    context "when the cache was refreshed and then cleared" do
      before do
        allow(client).to receive_messages(
          assignment: { topic.name => [Rdkafka::Consumer::Partition.new(0, 0)] },
          committed: { topic.name => [Rdkafka::Consumer::Partition.new(0, 0, 0, "test")] }
        )
      end

      it "queries Kafka again" do
        fetcher.find(topic, 0)
        fetcher.find(topic, 0)
        fetcher.clear(topic.subscription_group)
        fetcher.find(topic, 0)

        expect(client).to have_received(:committed).twice
      end
    end
  end
end
