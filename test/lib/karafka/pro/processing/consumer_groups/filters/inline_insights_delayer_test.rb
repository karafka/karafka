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
  let(:delayer) { described_class.new(topic, partition) }

  let(:topic) { build(:routing_topic) }
  let(:partition) { rand(100) }
  # Minitest reserves `message`
  let(:consumed_message) { build(:messages_message, topic: topic.name, partition: partition) }

  context "when there are no messages" do
    before { delayer.apply!([]) }

    it { assert_same false, delayer.applied? }
    it { assert_nil delayer.timeout }
    it { assert_equal :skip, delayer.action }
  end

  context "when insights exist" do
    before do
      Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.stubs(:find).with(topic, partition).returns(rand => rand)

      delayer.apply!([consumed_message])
    end

    it { assert_same false, delayer.applied? }
    it { assert_nil delayer.timeout }
    it { assert_equal :skip, delayer.action }
  end

  context "when insights do not exist" do
    before { delayer.apply!([consumed_message]) }

    it { assert_same true, delayer.applied? }
    it { assert_equal 5_000, delayer.timeout }
    it { assert_equal :pause, delayer.action }
  end
end
