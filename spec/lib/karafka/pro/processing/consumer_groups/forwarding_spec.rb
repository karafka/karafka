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

RSpec.describe_current do
  subject(:forwarder) do
    forwarding = described_class
    routing_topic = topic

    Class.new do
      include forwarding

      define_method(:topic) { routing_topic }

      def build(message, target_topic)
        build_forwarded_message(message, target_topic)
      end
    end.new
  end

  let(:topic) { build(:routing_topic) }
  let(:message) do
    build(
      :messages_message,
      raw_key: "key",
      raw_payload: "payload",
      raw_headers: { "custom" => "1" }
    )
  end

  it "expect to copy the message with the source headers" do
    expect(forwarder.build(message, "target")).to eq(
      topic: "target",
      key: "key",
      partition_key: message.partition.to_s,
      payload: "payload",
      headers: {
        "custom" => "1",
        "source_topic" => topic.name,
        "source_partition" => message.partition.to_s,
        "source_offset" => message.offset.to_s,
        "source_consumer_group" => topic.group.id
      }
    )
  end

  it "expect not to change the source message headers" do
    forwarder.build(message, "target")

    expect(message.raw_headers).to eq("custom" => "1")
  end
end
