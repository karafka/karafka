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
  it { assert_equal %i[filtering], described_class::FEATURES }

  describe "#handle_idle" do
    let(:consumer) do
      strategy = described_class

      Class.new(Karafka::BaseConsumer).new.tap do |instance|
        instance.singleton_class.include(strategy)
        instance.coordinator = coordinator
        instance.client = client
      end
    end

    let(:pause_calls) { [] }
    let(:coordinator) { build(:processing_coordinator_pro) }
    let(:topic_name) { coordinator.topic.name }
    let(:partition) { coordinator.partition }
    let(:cursor) { stub(offset: 7) }
    let(:marking_error) { Rdkafka::RdkafkaError.new(22) }
    let(:action) { :pause }
    let(:client) do
      stub(assignment_lost?: false)
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end
    let(:filter) do
      stub(
        timeout: 100,
        action: action,
        cursor: cursor,
        mark_as_consumed?: true,
        marking_method: :mark_as_consumed!,
        marking_cursor: cursor
      ).responds_like_instance_of(
        Karafka::Pro::Processing::ConsumerGroups::Coordinators::FiltersApplier
      )
    end

    before do
      client.stubs(:pause).with { |*args| pause_calls << args }.returns(true)
      coordinator.increment(:idle)
      coordinator.stubs(:filter).returns(filter)
      consumer.stubs(:mark_as_consumed!).raises(marking_error)
    end

    %i[pause seek].each do |filter_action|
      context "when marking raises and the filter wants to #{filter_action}" do
        let(:action) { filter_action }

        it "expect to go back to the cursor and raise" do
          error = assert_raises(Rdkafka::RdkafkaError) { consumer.handle_idle }

          assert_same marking_error, error
          assert_equal 1, pause_calls.size
          assert_equal [topic_name, partition, 7], pause_calls.first.first(3)
          assert_equal 4, pause_calls.first.size
          assert_kind_of Integer, pause_calls.first.last
          assert_same false, coordinator.manual_pause?
        end
      end
    end

    context "when marking raises and the filter wants to skip" do
      let(:action) { :skip }

      it "expect only to raise" do
        error = assert_raises(Rdkafka::RdkafkaError) { consumer.handle_idle }

        assert_same marking_error, error
        assert_empty pause_calls
      end
    end

    context "when marking raises and the partition was revoked" do
      before { coordinator.revoke }

      it "expect only to raise" do
        error = assert_raises(Rdkafka::RdkafkaError) { consumer.handle_idle }

        assert_same marking_error, error
        assert_empty pause_calls
      end
    end
  end
end
