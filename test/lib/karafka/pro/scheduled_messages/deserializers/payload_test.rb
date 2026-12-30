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
  let(:parsing) { described_class.new.call(scheduled_message) }

  # Minitest reserves `message`
  let(:scheduled_message) { stub.responds_like_instance_of(Karafka::Messages::Message) }
  let(:raw_payload) { '{"key":"value"}' }
  let(:headers) { {} }

  before do
    scheduled_message.stubs(
      raw_payload: raw_payload,
      headers: headers
    )
  end

  let(:raw_payload) { Zlib::Deflate.deflate('{"key":"value"}') }

  context "when JSON is parsed successfully" do
    it "returns a hash" do
      assert_kind_of Hash, parsing
    end

    it "returns a hash with symbolized keys" do
      assert_same true, parsing.keys.all?(Symbol)
    end

    it "returns a hash with expected values" do
      assert_equal({ key: "value" }, parsing)
    end
  end

  context "when JSON parsing fails" do
    let(:raw_payload) { Zlib::Deflate.deflate("invalid json") }

    it "raises a JSON::ParserError" do
      assert_raises(JSON::ParserError) { parsing }
    end
  end

  context "when data is not compressed" do
    let(:raw_payload) { "not compressed" }

    it "raises a Zlib::DataError" do
      assert_raises(Zlib::DataError) { parsing }
    end
  end
end
