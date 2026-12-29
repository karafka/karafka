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
  let(:builder) do
    Karafka::Routing::Builder.new.tap do |builder|
      builder.singleton_class.prepend described_class
    end
  end

  let(:topic) { builder.first.topics.first }

  describe "#scheduled_messages" do
    context "when defining scheduled messages without any extra settings" do
      before { builder.scheduled_messages("test_name") }

      it { assert_equal Karafka::Pro::ScheduledMessages::Consumer, topic.consumer }
      it { assert_same true, topic.scheduled_messages? }
    end

    context "when defining scheduled messages with extra settings" do
      before do
        builder.scheduled_messages("test_name") do
          max_messages 5
        end
      end

      it { assert_equal Karafka::Pro::ScheduledMessages::Consumer, topic.consumer }
      it { assert_same true, topic.scheduled_messages? }
      it { assert_equal 5, topic.max_messages }
      it { assert_equal 2, builder.first.topics.size }
      it { assert_equal 1, builder.size }
    end

    context "when defining multiple scheduled topics" do
      before do
        builder.scheduled_messages("test_name1") do
          max_messages 5
        end

        builder.scheduled_messages("test_name2")
      end

      it { assert_equal 4, builder.first.topics.size }
      it { assert_equal 1, builder.size }
    end
  end
end
