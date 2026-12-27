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
# imply any license or right beyond what is expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

RSpec.describe_current do
  subject(:consumer) do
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

  let(:ai_settings) { { active: true } }

  let(:topic) do
    build(:routing_subscription_group).topics.first.tap do |topic|
      topic.adaptive_iterator(**ai_settings)
    end
  end

  let(:coordinator) { build(:processing_coordinator_pro, topic: topic, seek_offset: nil) }
  let(:marked) { [] }
  let(:seeks) { [] }
  let(:client) do
    instance_double(
      Karafka::Connection::ConsumerGroups::Client,
      pause: true,
      assignment_lost?: false
    )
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
    marks = marked
    sks = seeks
    allow(client).to receive(:mark_as_consumed) do |message, _|
      marks << [:async, message.offset] || true
    end
    allow(client).to receive(:mark_as_consumed!) do |message, _|
      marks << [:sync, message.offset] || true
    end
    allow(client).to receive(:seek) { |message| sks << message.offset }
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

        expect(errors).to be_empty
        expect(consumer.seen).to eq([100, 101, 102, 103, 104])
        expect(marked).to eq([100, 101, 102, 103, 104].map { |offset| [:async, offset] })
        expect(raw.map(&:cleaned?)).to eq([true, true, true, true, true])
      end
    end

    context "when the Cleaner clean: keyword is passed with clean_after_yielding disabled" do
      let(:ai_settings) { { active: true, clean_after_yielding: false } }
      let(:body) { ->(consumer) { consumer.each(clean: true) { |message| consumer.seen << message.offset } } }

      it "processes every message and cleans it through the forwarded keyword" do
        run_flow

        expect(consumer.seen).to eq([100, 101, 102, 103, 104])
        expect(marked).to eq([100, 101, 102, 103, 104].map { |offset| [:async, offset] })
        expect(raw.map(&:cleaned?)).to eq([true, true, true, true, true])
      end
    end

    context "when no cleaning keyword is passed" do
      let(:body) { ->(consumer) { consumer.each { |message| consumer.seen << message.offset } } }

      it "processes every message and cleans it through clean_after_yielding" do
        run_flow

        expect(consumer.seen).to eq([100, 101, 102, 103, 104])
        expect(marked).to eq([100, 101, 102, 103, 104].map { |offset| [:async, offset] })
        expect(raw.map(&:cleaned?)).to eq([true, true, true, true, true])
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

        expect(consumer.seen).to eq([100, 101])
        expect(marked).to eq([[:async, 100]])
        expect(raw.map(&:cleaned?)).to eq([true, true, false, false, false])
      end
    end

    context "when shutdown starts mid-batch with the Cleaner clean: keyword" do
      let(:body) do
        lambda do |consumer|
          consumer.each(clean: true) do |message|
            consumer.seen << message.offset
            allow(Karafka::App).to receive(:done?).and_return(true) if message.offset == 101
          end
        end
      end

      it "seeks back to the first unprocessed message and leaves it and the rest uncleaned" do
        run_flow

        expect(consumer.seen).to eq([100, 101])
        expect(marked).to eq([100, 101].map { |offset| [:async, offset] })
        expect(seeks).to eq([102])
        expect(raw.map(&:cleaned?)).to eq([true, true, false, false, false])
      end
    end
  end
end
