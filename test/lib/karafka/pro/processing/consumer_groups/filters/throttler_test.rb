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
  let(:throttler) { described_class.new(max_messages, interval) }

  let(:max_messages) { 10 }
  let(:interval) { 100 }

  describe "#apply!" do
    context "when no messages are throttled" do
      let(:messages) { ["message"] }

      before { throttler.apply!(messages) }

      it { assert_same false, throttler.applied? }
      it { assert_equal :skip, throttler.action }
    end

    context "when some messages are throttled" do
      let(:throttled_message) { "throttled_message" }
      let(:messages) { ["message", throttled_message] }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        max_messages.times { throttler.apply!(["msg"]) }
      end

      it "sets #applied? to true" do
        throttler.apply!(messages)
        assert_same true, throttler.applied?
        assert_equal :pause, throttler.action
      end
    end

    context "when some messages were throttled but expired" do
      let(:throttled_message) { "throttled_message" }
      let(:interval) { 100 }
      let(:messages) { ["message", throttled_message] }

      before do
        max_messages.times { throttler.apply!(["msg"]) }
        throttler.apply!(messages)
        sleep(0.11)
      end

      it { assert_same true, throttler.applied? }
      it { assert_equal :seek, throttler.action }
      it { assert_equal "message", throttler.cursor }
    end

    context "when we hit the limit on one go but do not go beyond" do
      let(:messages) { Array.new(max_messages) { "msg" } }

      before { throttler.stubs(:monotonic_now).returns(0) }

      it "sets #applied? to false" do
        throttler.apply!(messages)
        assert_same false, throttler.applied?
      end

      it "expect not to remove last message when we reached limit" do
        throttler.apply!(messages)
        assert_equal max_messages, messages.size
      end
    end

    context "when we hit the limit on one go and go beyond" do
      let(:messages) { Array.new(max_messages + 1) { "msg" } }

      before { throttler.stubs(:monotonic_now).returns(0) }

      it "sets #applied? to true" do
        throttler.apply!(messages)
        assert_same true, throttler.applied?
      end

      it "expect not to remove last message when we reached limit" do
        throttler.apply!(messages)
        assert_equal max_messages, messages.size
      end
    end

    context "when the oldest batch leaves the window at the wake-up time" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(%w[a b c])
        throttler.stubs(:monotonic_now).returns(900)
        throttler.apply!(%w[d e f])
      end

      it "accepts nothing one millisecond before the oldest batch leaves" do
        throttler.stubs(:monotonic_now).returns(999)
        messages = %w[g h i]
        throttler.apply!(messages)
        assert_empty messages
      end

      it "accepts the freed slots once the oldest batch has left" do
        throttler.stubs(:monotonic_now).returns(1_000)
        messages = %w[g h i]
        throttler.apply!(messages)
        assert_equal %w[g h i], messages
      end
    end
  end

  describe "#timeout" do
    context "when the window is filled to the limit at one time" do
      before do
        throttler.stubs(:monotonic_now).returns(0)
        max_messages.times { throttler.apply!(["msg"]) }
      end

      it { assert_equal 100, throttler.timeout }
    end

    context "when the window holds batches accepted at different times" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(%w[a b c])
        throttler.stubs(:monotonic_now).returns(900)
        throttler.apply!(%w[d e f])
      end

      it "waits only until the oldest batch leaves the window" do
        assert_equal 100, throttler.timeout
      end

      it "pauses and points the cursor at the first refused message" do
        assert_equal :pause, throttler.action
        assert_equal "f", throttler.cursor
      end

      it "still pauses just before the oldest batch leaves" do
        throttler.stubs(:monotonic_now).returns(999)
        assert_equal 1, throttler.timeout
        assert_equal :pause, throttler.action
      end

      it "seeks once the oldest batch has left the window" do
        throttler.stubs(:monotonic_now).returns(1_000)
        assert_equal 0, throttler.timeout
        assert_equal :seek, throttler.action
      end

      it "never returns a negative timeout" do
        throttler.stubs(:monotonic_now).returns(5_000)
        assert_equal 0, throttler.timeout
      end
    end

    context "when the oldest batch leaves before the minimum pause ends" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(%w[a b c])
        throttler.stubs(:monotonic_now).returns(950)
        throttler.apply!(%w[d e f])
      end

      it "waits for the minimum pause, not until the oldest batch leaves" do
        assert_equal 100, throttler.timeout
      end

      it "still pauses while the minimum pause is not over" do
        throttler.stubs(:monotonic_now).returns(1_000)
        assert_equal 50, throttler.timeout
        assert_equal :pause, throttler.action
      end

      it "pauses one millisecond before the minimum pause ends" do
        throttler.stubs(:monotonic_now).returns(1_049)
        assert_equal 1, throttler.timeout
        assert_equal :pause, throttler.action
      end

      it "seeks once the minimum pause is over" do
        throttler.stubs(:monotonic_now).returns(1_050)
        assert_equal 0, throttler.timeout
        assert_equal :seek, throttler.action
      end
    end

    context "when the oldest batch leaves just after the minimum pause ends" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(%w[a b c])
        throttler.stubs(:monotonic_now).returns(899)
        throttler.apply!(%w[d e f])
      end

      it "waits until the oldest batch leaves, not just for the minimum pause" do
        assert_equal 101, throttler.timeout
      end
    end

    context "when several batches are kept and only one message is refused" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(%w[a b])
        throttler.stubs(:monotonic_now).returns(300)
        throttler.apply!(%w[c d])
        throttler.stubs(:monotonic_now).returns(900)
        throttler.apply!(%w[e f])
      end

      it "waits until the oldest of the kept batches leaves, not the newest" do
        assert_equal 100, throttler.timeout
      end
    end

    context "when a later batch is refused in full" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(Array.new(5) { "msg" })
        throttler.stubs(:monotonic_now).returns(400)
        throttler.apply!(["late"])
      end

      it "waits until the oldest batch leaves, not a full interval" do
        assert_equal 600, throttler.timeout
      end
    end

    context "when a poll accepts no message" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!([])
        throttler.stubs(:monotonic_now).returns(100)
        throttler.apply!(Array.new(6) { "msg" })
      end

      it "does not wait on the poll that accepted nothing" do
        assert_equal 1_000, throttler.timeout
      end
    end

    context "when the limit is zero" do
      let(:throttler) { described_class.new(0, 100) }

      before do
        throttler.stubs(:monotonic_now).returns(0)
        throttler.apply!(["msg"])
      end

      it "pauses for a full interval" do
        assert_equal 100, throttler.timeout
        assert_equal :pause, throttler.action
      end
    end

    context "when driven by uneven batches on a virtual clock" do
      let(:max_messages) { 5 }
      let(:interval) { 1_000 }

      it "never lets any window accept more than the limit and pauses more than once" do
        now = 0
        next_offset = 0
        total = 40
        sizes = [1, 4, 2, 3]
        log = []
        pauses = 0

        200.times do |i|
          break if next_offset >= total

          size = [sizes[i % sizes.size], total - next_offset].min
          batch = (next_offset...(next_offset + size)).to_a
          throttler.stubs(:monotonic_now).returns(now)
          throttler.apply!(batch)
          accepted = size - batch.size
          next_offset += accepted
          log << [now, accepted]
          next unless throttler.applied?

          pauses += 1 if throttler.action == :pause
          now += throttler.timeout + 5
        end

        log.each do |(from, _)|
          window = log
            .select { |(ts, _)| ts >= from && ts < from + interval }
            .sum { |(_, count)| count }
          assert_operator window, :<=, max_messages
        end

        assert_operator pauses, :>, 1
      end
    end
  end
end
