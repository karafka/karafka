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
  let(:action) { described_class.new(admin: admin) }

  let(:admin) { stub.responds_like_instance_of(Karafka::Pro::Actions::Admin) }
  let(:cluster_metadata) do
    Struct.new(:topics).new([{ topic_name: "orders", partition_count: 2, partitions: [] }])
  end
  let(:timestamp) { Time.new(2026, 1, 2, 5, 4, 5.123r, "+02:00") }
  let(:kafka_message) do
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

  # Arguments of all the calls that each of the admin methods received
  let(:admin_calls) { Hash.new { |hash, name| hash[name] = [] } }

  # Stubs the admin methods with the given results and records their calls
  def stub_admin(results)
    results.each do |name, result|
      admin.stubs(name).with { |*args| admin_calls[name] << args }.returns(result)
    end
  end

  before do
    stub_admin(cluster_info: cluster_metadata, read_topic: [kafka_message])
  end

  it "expect to return the message details with the raw payload" do
    assert_equal([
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
    ], action.call(topic_name: "orders", partition: 1))
  end

  it "expect to read the 10 newest messages by default" do
    action.call(topic_name: "orders", partition: 1)

    assert_equal [["orders", 1, 10, -1]], admin_calls[:read_topic]
  end

  it "expect to read from a given offset" do
    action.call(topic_name: "orders", partition: 1, start_offset: 3, count: 2)

    assert_equal [["orders", 1, 2, 3]], admin_calls[:read_topic]
  end

  it "expect to cut the payload to the given size" do
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 3).first

    assert_equal ["pay", 7, true], row.values_at(:payload, :payload_size, :payload_truncated)
  end

  it "expect not to mark a payload of exactly the given size as truncated" do
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 7).first

    assert_equal ["payload", false], row.values_at(:payload, :payload_truncated)
  end

  context "when the payload, key and headers are not valid UTF-8" do
    let(:binary) { "\xFF\x00".b }
    let(:kafka_message) do
      build(
        :messages_message,
        raw_payload: binary,
        raw_key: binary,
        raw_headers: { "h" => binary }
      )
    end

    it "expect to return them in Base64 with their encodings" do
      row = action.call(topic_name: "orders", partition: 0)

      assert_equal ["/wA=", "base64", "/wA=", "base64", [{ name: "h", value: "/wA=", encoding: "base64" }]], row.first.values_at(:payload, :payload_encoding, :key, :key_encoding, :headers)
      assert_kind_of String, JSON.generate(row)
    end
  end

  context "when text values look like Base64" do
    let(:kafka_message) do
      build(:messages_message, raw_payload: "/wA=", raw_key: "/wA=", raw_headers: { "h" => "/wA=" })
    end

    it "expect to mark them as UTF-8" do
      row = action.call(topic_name: "orders", partition: 0).first

      assert_equal %w[utf8 utf8], row.values_at(:payload_encoding, :key_encoding)
      assert_equal [{ name: "h", value: "/wA=", encoding: "utf8" }], row[:headers]
    end
  end

  context "when the cut falls inside a multi-byte character" do
    let(:kafka_message) { build(:messages_message, raw_payload: "a#{"ż" * 600}") }

    it "expect to keep UTF-8 and cut at the character boundary" do
      row = action.call(topic_name: "orders", partition: 0).first

      assert_equal "utf8", row[:payload_encoding]
      assert_equal "a#{"ż" * 499}", row[:payload]
      assert_equal [1_201, true], row.values_at(:payload_size, :payload_truncated)
    end
  end

  context "when a binary payload is cut" do
    let(:kafka_message) { build(:messages_message, raw_payload: "\xFF\x00\x01".b) }

    it "expect to return the cut bytes in Base64" do
      row = action.call(topic_name: "orders", partition: 0, max_payload_size: 2).first

      assert_equal ["/wA=", "base64", true], row.values_at(:payload, :payload_encoding, :payload_truncated)
    end
  end

  context "when the topic deserializers raise" do
    let(:kafka_message) do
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

      assert_equal ["k", "{}"], row.values_at(:key, :payload)
      assert_equal [{ name: "h", value: "v", encoding: "utf8" }], row[:headers]
    end
  end

  context "when the message has no payload" do
    let(:kafka_message) { build(:messages_message, raw_payload: nil) }

    it "expect to return nil payload details" do
      row = action.call(topic_name: "orders", partition: 0).first

      assert_equal [nil, nil, nil, false], row.values_at(:payload, :payload_encoding, :payload_size, :payload_truncated)
    end
  end

  it "expect not to read a topic that does not exist" do
    error = assert_raises(Karafka::Pro::Actions::Errors::NotFoundError) { action.call(topic_name: "missing", partition: 0) }

    assert_equal "missing", error.message
    assert_empty admin_calls[:read_topic]
  end

  it "expect not to read a partition that does not exist" do
    error = assert_raises(Karafka::Pro::Actions::Errors::NotFoundError) { action.call(topic_name: "orders", partition: 2) }

    assert_equal "orders/2", error.message
    assert_empty admin_calls[:read_topic]
  end
end
