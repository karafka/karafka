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

  describe "#handle_idle" do
    subject(:consumer) do
      strategy = described_class

      Class.new(Karafka::BaseConsumer).new.tap do |instance|
        instance.singleton_class.include(strategy)
        instance.coordinator = coordinator
        instance.client = client
      end
    end

    let(:coordinator) { build(:processing_coordinator_pro) }
    let(:topic_name) { coordinator.topic.name }
    let(:partition) { coordinator.partition }
    let(:cursor) { instance_double(Karafka::Messages::Message, offset: 7) }
    let(:marking_error) { Rdkafka::RdkafkaError.new(22) }
    let(:action) { :pause }
    let(:client) do
      instance_double(
        Karafka::Connection::ConsumerGroups::Client,
        assignment_lost?: false,
        pause: true
      )
    end
    let(:filter) do
      instance_double(
        Karafka::Pro::Processing::ConsumerGroups::Coordinators::FiltersApplier,
        timeout: 100,
        action: action,
        cursor: cursor,
        mark_as_consumed?: true,
        marking_method: :mark_as_consumed!,
        marking_cursor: cursor
      )
    end

    before do
      coordinator.increment(:idle)
      allow(coordinator).to receive(:filter).and_return(filter)
      allow(consumer).to receive(:mark_as_consumed!).and_raise(marking_error)
    end

    %i[pause seek].each do |filter_action|
      context "when marking raises and the filter wants to #{filter_action}" do
        let(:action) { filter_action }

        it "expect to go back to the cursor and raise" do
          expect { consumer.handle_idle }.to raise_error(marking_error)
          expect(client)
            .to have_received(:pause)
            .with(topic_name, partition, 7, kind_of(Integer))
          expect(coordinator.manual_pause?).to be(false)
        end
      end
    end

    context "when marking raises and the filter wants to skip" do
      let(:action) { :skip }

      it "expect only to raise" do
        expect { consumer.handle_idle }.to raise_error(marking_error)
        expect(client).not_to have_received(:pause)
      end
    end

    context "when marking raises and the partition was revoked" do
      before { coordinator.revoke }

      it "expect only to raise" do
        expect { consumer.handle_idle }.to raise_error(marking_error)
        expect(client).not_to have_received(:pause)
      end
    end
  end
end
