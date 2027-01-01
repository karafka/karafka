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
  let(:watermarks) { { "orders" => { 0 => [2, 5], 1 => [3, 8] } } }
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

  # Row entry of a header with a short UTF-8 name
  def header(name, value, encoding, truncated)
    {
      name: name, name_encoding: "utf8", name_truncated: false,
      value: value, value_encoding: encoding, value_truncated: truncated
    }
  end

  before do
    stub_admin(cluster_info: cluster_metadata, read_topic: [kafka_message], read_watermark_offsets: watermarks)
  end

  it "expect to return the message details with the raw payload" do
    assert_equal([
      {
        partition: 1,
        offset: 7,
        timestamp: "2026-01-02T03:04:05.123Z",
        key: "k",
        key_encoding: "utf8",
        key_truncated: false,
        headers: [
          header("h", "v", "utf8", false),
          header("many", "a", "utf8", false),
          header("many", "b", "utf8", false)
        ],
        payload: "payload",
        payload_encoding: "utf8",
        payload_size: 7,
        payload_truncated: false,
        headers_truncated: false
      }
    ], action.call(topic_name: "orders", partition: 1).rows)
  end

  it "expect to return the watermarks of the partition" do
    output = action.call(topic_name: "orders", partition: 1)

    assert_equal({ low_watermark: 3, high_watermark: 8 }, output.meta)
    assert_equal [[{ "orders" => [1] }]], admin_calls[:read_watermark_offsets]
  end

  context "when no messages are read" do
    before { stub_admin(read_topic: []) }

    it "expect to return the watermarks with no rows" do
      output = action.call(topic_name: "orders", partition: 0)

      assert_empty output.rows
      assert_equal({ low_watermark: 2, high_watermark: 5 }, output.meta)
    end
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
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 3).rows.first

    assert_equal ["pay", 7, true], row.values_at(:payload, :payload_size, :payload_truncated)
  end

  it "expect not to mark a payload of exactly the given size as truncated" do
    row = action.call(topic_name: "orders", partition: 1, max_payload_size: 7).rows.first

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
      row = action.call(topic_name: "orders", partition: 0).rows

      assert_equal ["/wA=", "base64", "/wA=", "base64", [header("h", "/wA=", "base64", false)]], row.first.values_at(:payload, :payload_encoding, :key, :key_encoding, :headers)
      assert_kind_of String, JSON.generate(row)
    end
  end

  context "when text values look like Base64" do
    let(:kafka_message) do
      build(:messages_message, raw_payload: "/wA=", raw_key: "/wA=", raw_headers: { "h" => "/wA=" })
    end

    it "expect to mark them as UTF-8" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal %w[utf8 utf8], row.values_at(:payload_encoding, :key_encoding)
      assert_equal [header("h", "/wA=", "utf8", false)], row[:headers]
    end
  end

  context "when the cut falls inside a multi-byte character" do
    let(:kafka_message) { build(:messages_message, raw_payload: "a#{"ż" * 600}") }

    it "expect to keep UTF-8 and cut at the character boundary" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal "utf8", row[:payload_encoding]
      assert_equal "a#{"ż" * 499}", row[:payload]
      assert_equal [1_201, true], row.values_at(:payload_size, :payload_truncated)
    end
  end

  context "when a binary payload is cut" do
    let(:kafka_message) { build(:messages_message, raw_payload: "\xFF\x00\x01".b) }

    it "expect to return the cut bytes in Base64" do
      row = action.call(topic_name: "orders", partition: 0, max_payload_size: 2).rows.first

      assert_equal ["/wA=", "base64", true], row.values_at(:payload, :payload_encoding, :payload_truncated)
    end
  end

  context "when the key and a header value are bigger than the limit" do
    let(:kafka_message) do
      build(
        :messages_message,
        raw_key: "a#{"ż" * 600}",
        raw_headers: { "text" => "a#{"ż" * 600}", "binary" => "\xFF".b * 1_001, "fits" => "b" * 1_000 }
      )
    end

    it "expect to cut the key at a character boundary" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal ["a#{"ż" * 499}", "utf8", true], row.values_at(:key, :key_encoding, :key_truncated)
    end

    it "expect to cut each header value and mark only the cut ones" do
      headers = action.call(topic_name: "orders", partition: 0).rows.first[:headers]

      assert_equal(
        [
          header("text", "a#{"ż" * 499}", "utf8", true),
          header("binary", ["\xFF".b * 1_000].pack("m0"), "base64", true),
          header("fits", "b" * 1_000, "utf8", false)
        ],
        headers
      )
    end

    it "expect not to apply the payload size to them" do
      row = action.call(topic_name: "orders", partition: 0, max_payload_size: 0).rows.first

      assert_equal 999, row[:key].bytesize
      assert_equal 1_000, row[:headers].last[:value].bytesize
    end
  end

  context "when a header name is not valid UTF-8 or is bigger than the limit" do
    let(:kafka_message) do
      build(:messages_message, raw_headers: { "\xFFh".b => "v", "ż" * 501 => "w", "n" * 1_000 => "x" })
    end

    it "expect to encode and cut the names like the values" do
      output = action.call(topic_name: "orders", partition: 0).rows
      headers = output.first[:headers]

      assert_equal(
        [["/2g=", "base64", false], ["ż" * 500, "utf8", true], ["n" * 1_000, "utf8", false]],
        headers.map { |details| details.values_at(:name, :name_encoding, :name_truncated) }
      )
      assert_equal %w[v w x], headers.map { |details| details[:value] }
      assert_kind_of String, JSON.generate(output)
    end
  end

  context "when a message has more header values than the limit" do
    let(:kafka_message) do
      build(:messages_message, raw_headers: { "a" => Array.new(60, &:to_s), "b" => Array.new(41, &:to_s) })
    end

    it "expect to return the first ones and mark the row" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal [100, true], [row[:headers].size, row[:headers_truncated]]
      assert_equal %w[b 39], row[:headers].last.values_at(:name, :value)
    end

    context "when there are exactly as many as the limit" do
      let(:kafka_message) { build(:messages_message, raw_headers: { "a" => Array.new(100, &:to_s) }) }

      it "expect not to mark the row" do
        row = action.call(topic_name: "orders", partition: 0).rows.first

        assert_equal [100, false], [row[:headers].size, row[:headers_truncated]]
      end
    end
  end

  context "when the message has no key" do
    let(:kafka_message) { build(:messages_message, raw_key: nil) }

    it "expect to return nil key details" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal [nil, nil, false], row.values_at(:key, :key_encoding, :key_truncated)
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
      row = action.call(topic_name: "orders", partition: 0).rows.first

      assert_equal ["k", "{}"], row.values_at(:key, :payload)
      assert_equal [header("h", "v", "utf8", false)], row[:headers]
    end
  end

  context "when the message has no payload" do
    let(:kafka_message) { build(:messages_message, raw_payload: nil) }

    it "expect to return nil payload details" do
      row = action.call(topic_name: "orders", partition: 0).rows.first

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
