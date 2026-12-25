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
  it { expect(described_class::FEATURES).to eq(%i[filtering]) }

  describe "#handle_before_user_consume" do
    subject(:consumer) { build_consumer }

    let(:topic) { build(:routing_topic, name: "events") }
    let(:coordinator) { build(:processing_coordinator_pro, topic: topic) }
    let(:producer) { instance_double(WaterDrop::Producer, produce_many_sync: []) }
    let(:client) { instance_double(Karafka::Connection::ConsumerGroups::Client, assignment_lost?: false) }
    let(:fresh) { build(:messages_message, timestamp: Time.now.utc) }
    let(:expired) { build(:messages_message, timestamp: Time.now.utc - 120) }
    let(:expirer) { coordinator.filter.filters.first }

    def build_consumer
      instance = Class.new(Karafka::BaseConsumer).new
      instance.coordinator = coordinator
      instance.producer = producer
      instance.client = client
      instance.singleton_class.include(Karafka::Pro::BaseConsumer)
      instance.singleton_class.include(described_class)
      instance
    end

    before { topic.expire_in(60_000, dispatch_to: "late_events") }

    context "when nothing expired" do
      before { expirer.apply!([fresh]) }

      it "expect not to dispatch" do
        consumer.handle_before_user_consume

        expect(producer).not_to have_received(:produce_many_sync)
      end

      it "expect not to need the shared lock" do
        coordinator.shared_mutex.synchronize do
          expect { consumer.handle_before_user_consume }.not_to raise_error
        end
      end
    end

    context "when a message expired" do
      before { expirer.apply!([expired, fresh]) }

      it "expect to dispatch only the expired message" do
        consumer.handle_before_user_consume

        expect(producer).to have_received(:produce_many_sync)
          .with([hash_including(topic: "late_events", payload: expired.raw_payload)])
          .once
      end

      it "expect to dispatch once when another consumer waits for the dispatch" do
        other_consumer = build_consumer
        other = nil

        allow(producer).to receive(:produce_many_sync) do
          other ||= Thread.new { other_consumer.handle_before_user_consume }
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
          sleep(0.01) until other.stop? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          []
        end

        consumer.handle_before_user_consume

        expect(other.join(10)).to eq(other)
        expect(producer).to have_received(:produce_many_sync).once
      end
    end

    context "when the dispatch fails" do
      before do
        expirer.apply!([expired])
        allow(producer).to receive(:produce_many_sync).and_raise(WaterDrop::Errors::ProduceManyError)
      end

      it "expect to keep the message pending" do
        expect { consumer.handle_before_user_consume }
          .to raise_error(Karafka::Errors::ExpiredDispatchError, "late_events")

        expect(expirer.pending).to eq([expired])
      end
    end
  end
end
