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
  end

  describe "#timeout" do
    before do
      throttler.stubs(:monotonic_now).returns(0)
      max_messages.times { throttler.apply!(["msg"]) }
    end

    it { assert_equal 100, throttler.timeout }
  end
end
