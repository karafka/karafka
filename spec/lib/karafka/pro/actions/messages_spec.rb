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
  subject(:action) { described_class.new(admin: admin) }

  let(:admin) { instance_double(Karafka::Pro::Actions::ReadOnlyAdmin) }
  let(:metadata) do
    Struct.new(:topics).new([{ topic_name: "orders", partition_count: 2, partitions: [] }])
  end
  let(:timestamp) { Time.new(2026, 1, 2, 5, 4, 5.123r, "+02:00") }
  let(:message) do
    build(
      :messages_message,
      topic: "orders",
      partition: 1,
      offset: 7,
      timestamp: timestamp,
      raw_key: "k",
      raw_headers: { "h" => "v", "many" => %w[a b] },
      raw_payload: "payload"
    )
  end

  before do
    allow(admin).to receive_messages(cluster_info: metadata, read_topic: [message])
  end

  it "expect to return the message details with the raw payload" do
    expect(action.call(topic_name: "orders", partition: 1)).to eq(
      [
        {
          partition: 1,
          offset: 7,
          timestamp: "2026-01-02T03:04:05.123Z",
          key: "k",
          key_encoding: "utf8",
          headers: [
            { name: "h", value: "v", encoding: "utf8" },
            { name: "many", value: "a", encoding: "utf8" },
            { name: "many", value: "b", encoding: "utf8" }
          ],
          payload: "payload",
          payload_encoding: "utf8",
          payload_size: 7,
          payload_truncated: false
        }
      ]
    )
  end

  it "expect to read the 10 newest messages by default" do
    action.call(topic_name: "orders", partition: 1)

    expect(admin).to have_received(:read_topic).with("orders", 1, 10, -1)
  end

  it "expect to read from a given offset" do
    action.call(topic_name: "orders", partition: 1, start_offset: 3, count: 2)

    expect(admin).to have_received(:read_topic).with("orders", 1, 2, 3)
  end

  it "expect to cut the payload to the given size" do
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 3).first

    expect(row.values_at(:payload, :payload_size, :payload_truncated)).to eq(["pay", 7, true])
  end

  it "expect not to mark a payload of exactly the given size as truncated" do
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 7).first

    expect(row.values_at(:payload, :payload_truncated)).to eq(["payload", false])
  end

  context "when the payload, key and headers are not valid UTF-8" do
    let(:binary) { "\xFF\x00".b }
    let(:message) do
      build(
        :messages_message,
        raw_payload: binary,
        raw_key: binary,
        raw_headers: { "h" => binary }
      )
    end

    it "expect to return them in Base64 with their encodings" do
      row = action.call(topic_name: "orders", partition: 0)

      expect(row.first.values_at(:payload, :payload_encoding, :key, :key_encoding, :headers))
        .to eq(["/wA=", "base64", "/wA=", "base64", [{ name: "h", value: "/wA=", encoding: "base64" }]])
      expect { JSON.generate(row) }.not_to raise_error
    end
  end

  context "when text values look like Base64" do
    let(:message) do
      build(:messages_message, raw_payload: "/wA=", raw_key: "/wA=", raw_headers: { "h" => "/wA=" })
    end

    it "expect to mark them as UTF-8" do
      row = action.call(topic_name: "orders", partition: 0).first

      expect(row.values_at(:payload_encoding, :key_encoding)).to eq(%w[utf8 utf8])
      expect(row[:headers]).to eq([{ name: "h", value: "/wA=", encoding: "utf8" }])
    end
  end

  context "when the cut falls inside a multi-byte character" do
    let(:message) { build(:messages_message, raw_payload: "a#{"ż" * 600}") }

    it "expect to keep UTF-8 and cut at the character boundary" do
      row = action.call(topic_name: "orders", partition: 0).first

      expect(row[:payload_encoding]).to eq("utf8")
      expect(row[:payload]).to eq("a#{"ż" * 499}")
      expect(row.values_at(:payload_size, :payload_truncated)).to eq([1_201, true])
    end
  end

  context "when a binary payload is cut" do
    let(:message) { build(:messages_message, raw_payload: "\xFF\x00\x01".b) }

    it "expect to return the cut bytes in Base64" do
      row = action.call(topic_name: "orders", partition: 0, max_payload_size: 2).first

      expect(row.values_at(:payload, :payload_encoding, :payload_truncated)).to eq(["/wA=", "base64", true])
    end
  end

  context "when the topic deserializers raise" do
    let(:message) do
      failing = ->(_) { raise StandardError }
      deserializers = Karafka::Routing::Features::ConsumerGroups::Deserializers::Config.new(
        active: true, payload: failing, key: failing, headers: failing
      )

      build(:messages_message, raw_key: "k", raw_headers: { "h" => "v" }).tap do |built|
        built.metadata.deserializers = deserializers
      end
    end

    it "expect not to deserialize the key, headers or payload" do
      row = action.call(topic_name: "orders", partition: 0).first

      expect(row.values_at(:key, :payload)).to eq(["k", "{}"])
      expect(row[:headers]).to eq([{ name: "h", value: "v", encoding: "utf8" }])
    end
  end

  context "when the message has no payload" do
    let(:message) { build(:messages_message, raw_payload: nil) }

    it "expect to return nil payload details" do
      row = action.call(topic_name: "orders", partition: 0).first

      expect(row.values_at(:payload, :payload_encoding, :payload_size, :payload_truncated))
        .to eq([nil, nil, nil, false])
    end
  end

  it "expect not to read a topic that does not exist" do
    expect { action.call(topic_name: "missing", partition: 0) }
      .to raise_error(Karafka::Pro::Actions::Errors::NotFoundError, "missing")
    expect(admin).not_to have_received(:read_topic)
  end

  it "expect not to read a partition that does not exist" do
    expect { action.call(topic_name: "orders", partition: 2) }
      .to raise_error(Karafka::Pro::Actions::Errors::NotFoundError, "orders/2")
    expect(admin).not_to have_received(:read_topic)
  end
end
