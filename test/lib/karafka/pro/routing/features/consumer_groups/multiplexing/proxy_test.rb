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
  let(:builder) { Karafka::Routing::Builder.new }

  let(:topic) { builder.first.topics.first }

  describe "#multiplexing" do
    before do
      builder.draw do
        consumer_group(:a) do
          subscription_group(:test) do
            multiplexing(min: 2, max: 3)

            topic(:test) { active(false) }
          end
        end
      end
    end

    it { assert_equal 2, topic.subscription_group_details[:multiplexing_min] }
    it { assert_equal 3, topic.subscription_group_details[:multiplexing_max] }
    it { assert_equal "test", topic.subscription_group_details[:name] }
  end

  context "when consumer group level multiplexing surrounds a subscription group block" do
    let(:consumer_group) { builder.first }
    let(:details) { consumer_group.topics.to_h { |topic| [topic.name, topic.subscription_group_details] } }
    let(:groups) { consumer_group.subscription_groups.map { |sg| sg.topics.map(&:name) } }

    before do
      builder.draw do
        consumer_group(:a) do
          multiplexing(max: 2)

          topic(:a) { active(false) }
          subscription_group(:s) { topic(:b) { active(false) } }
          topic(:c) { active(false) }
        end
      end
    end

    it { assert_equal details["a"], details["c"] }
    it { assert_equal 2, details["c"][:multiplexing_max] }
    it { assert_equal({ name: "s" }, details["b"]) }
    it { assert_equal [%w[a c], %w[a c], %w[b]], groups }
  end
end
