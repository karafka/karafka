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
end
