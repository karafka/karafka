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
  let(:delayer) { described_class.new(5_000) }

  let(:old) { build(:messages_message, timestamp: Time.now.utc - 6) }
  let(:young) { build(:messages_message) }

  context "when there are no messages" do
    before { delayer.apply!([]) }

    it { assert_same false, delayer.applied? }
    it { assert_equal 0, delayer.timeout }
    it { assert_equal :skip, delayer.action }
  end

  context "when there are only too young messages" do
    let(:messages) { [young] }

    before { delayer.apply!(messages) }

    it { assert_same true, delayer.applied? }
    it { assert_operator delayer.timeout, :>, 4_000 }
    it { assert_equal young, delayer.cursor }
    it { assert_equal :pause, delayer.action }
    it { assert_equal 0, messages.size }
  end

  context "when there are only old enough messages" do
    let(:messages) { [old] }

    before { delayer.apply!(messages) }

    it { assert_same false, delayer.applied? }
    it { assert_equal 0, delayer.timeout }
    it { assert_equal :skip, delayer.action }
    it { assert_nil delayer.cursor }
    it { assert_equal 1, messages.size }
  end

  context "when we get some old and young messages" do
    let(:messages) { [old, young] }

    before { delayer.apply!(messages) }

    it { assert_same true, delayer.applied? }
    it { assert_operator delayer.timeout, :>, 4_000 }
    it { assert_equal :pause, delayer.action }
    it { assert_equal young, delayer.cursor }
    it { assert_equal [old], messages }
  end

  context "when the delay is not an exact fraction of a second" do
    let(:delayer) { described_class.new(1_100) }

    # A sub-ms part over half a ms: the border is then not ms-aligned, and `round(3)` would give a
    # different border than the `floor(3)` we use
    let(:now) { Time.at(1_753_910_400, 123_789).utc }

    # The 1_100 ms border, rounded down to ms
    let(:border) { Time.at(1_753_910_399, 23_000).utc }

    before { Time.stubs(:now).returns(now) }

    context "when a message is exactly on the border" do
      let(:messages) { [build(:messages_message, timestamp: border)] }

      before { delayer.apply!(messages) }

      it { assert_equal 1, messages.size }
      it { assert_same false, delayer.applied? }
    end

    context "when a message is 1 ms before the border" do
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_399, 22_000).utc)] }

      before { delayer.apply!(messages) }

      it { assert_equal 1, messages.size }
      it { assert_same false, delayer.applied? }
    end

    context "when a message is 1 ms after the border" do
      let(:messages) { [build(:messages_message, timestamp: Time.at(1_753_910_399, 24_000).utc)] }

      before { delayer.apply!(messages) }

      it { assert_equal 0, messages.size }
      it { assert_same true, delayer.applied? }
    end

    context "when a whole batch is old enough" do
      let(:messages) do
        (0...1_000).map do |i|
          build(:messages_message, timestamp: Time.at(1_753_910_300, i * 1_000).utc)
        end
      end

      let(:allocated) do
        # Warm up, so one-time allocations are not counted
        delayer.apply!(messages.dup)

        before = GC.stat(:total_allocated_objects)
        delayer.apply!(messages.dup)
        GC.stat(:total_allocated_objects) - before
      end

      # Reading a message's timestamp is a `Forwardable` delegation that allocates one object per
      # call on Ruby 3.3 and 3.4 and none on 4.0+. That read is the floor of what apply! costs per
      # message on this Ruby; the filter loop must add less than one object per message on top.
      let(:timestamp_reads) do
        messages.each { |message| message.timestamp }

        before = GC.stat(:total_allocated_objects)
        messages.each { |message| message.timestamp }
        GC.stat(:total_allocated_objects) - before
      end

      before do
        skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)
      end

      it "expect not to allocate per message" do
        assert_operator allocated, :<, timestamp_reads + 500
      end
    end
  end
end
