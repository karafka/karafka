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
  let(:action) { described_class.new }

  let(:consumer) { Karafka::Pro::BaseConsumer }
  let(:topic) { Struct.new(:name, :consumer, :active?).new("orders", consumer, true) }
  let(:subscription_group) { Struct.new(:id, :topics).new("sg", [topic]) }
  let(:group) do
    Struct.new(:id, :group_type, :subscription_groups).new("cg", :consumer, [subscription_group])
  end

  before do
    Karafka::App.stubs(:routes).returns([group])
    Karafka.stubs(:root).returns(Karafka.gem_root)
  end

  it "expect to return routed topics with consumers source location" do
    row = action.call.first

    assert_equal({ group_id: "cg",
      group_type: "consumer",
      subscription_group_id: "sg",
      topic_name: "orders",
      active: true,
      consumer: "Karafka::Pro::BaseConsumer" }, row.slice(:group_id, :group_type, :subscription_group_id, :topic_name, :active, :consumer))
    assert_equal "lib/karafka/pro/base_consumer.rb", row[:source_location][:path]
    assert_kind_of Integer, row[:source_location][:line]
  end

  context "when the consumer is defined outside of the application root" do
    before { Karafka.stubs(:root).returns(Pathname.new("/nonexistent")) }

    it "expect to return the absolute path" do
      assert_equal Karafka.gem_root.join("lib/karafka/pro/base_consumer.rb").to_s, action.call.first[:source_location][:path]
    end
  end

  context "when the consumer is anonymous" do
    let(:consumer) { Class.new }

    it { assert_equal({ consumer: nil, source_location: nil }, action.call.first.slice(:consumer, :source_location)) }
  end

  context "when there is no consumer" do
    let(:consumer) { nil }

    it { assert_equal({ consumer: nil, source_location: nil }, action.call.first.slice(:consumer, :source_location)) }
  end
end
