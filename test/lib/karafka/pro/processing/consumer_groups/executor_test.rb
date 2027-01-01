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
  let(:on_before_schedule_tick_calls) { [] }
  let(:on_tick_calls) { [] }

  let(:executor) { described_class.new(group_id, client, coordinator) }

  let(:group_id) { rand.to_s }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }
  let(:coordinator) { build(:processing_coordinator) }
  let(:topic) { coordinator.topic }
  let(:messages) { [build(:messages_message)] }
  let(:coordinator) { build(:processing_coordinator) }
  let(:consumer) do
    ClassBuilder.inherit(topic.consumer) do
      def consume
      end
    end.new
  end

  before do
    # Built before the stub, as it uses the stubbed method
    consumer
    topic.consumer.stubs(:new).returns(consumer)
  end

  describe "#after_eofed" do
    it "expect to run consumer on_after_eofed" do
      calls = []
      consumer.stubs(:on_after_eofed).with { |*args| calls << args }
      executor.after_eofed

      assert_equal [[]], calls
    end
  end

  describe "#before_schedule_periodic" do
    before { consumer.stubs(:on_before_schedule_tick).with { |*args| on_before_schedule_tick_calls << args } }

    it do
      executor.before_schedule_periodic
    end

    it "expect to run consumer on_before_schedule" do
      executor.before_schedule_periodic
      assert_equal [[]], on_before_schedule_tick_calls
    end
  end

  describe "#periodic" do
    before do
      consumer.stubs(:on_tick).with { |*args| on_tick_calls << args }
      executor.periodic
    end

    it "expect to run consumer on_tick" do
      assert_equal [[]], on_tick_calls
    end
  end
end
