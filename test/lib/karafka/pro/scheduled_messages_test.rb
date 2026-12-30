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
  describe ".schedule" do
    let(:schedule_calls) { [] }

    let(:proxy_args) { { key1: "value1", key2: "value2" } }
    let(:expected_result) { { wrapped_message: "message" } }

    before do
      Karafka::Pro::ScheduledMessages::Proxy
        .stubs(:schedule)
        .with { |*args| schedule_calls << args }
        .returns(expected_result)
    end

    it "delegates to Proxy.schedule with the correct arguments" do
      result = described_class.schedule(**proxy_args)
      assert_equal [[proxy_args]], schedule_calls
      assert_equal expected_result, result
    end

    it "returns the result from Proxy.schedule" do
      result = described_class.schedule(**proxy_args)
      assert_equal expected_result, result
    end

    context "when Proxy.schedule raises an error" do
      before do
        Karafka::Pro::ScheduledMessages::Proxy.stubs(:schedule).raises(StandardError, "Proxy error")
      end

      it "raises the same error" do
        error = assert_raises(StandardError) { described_class.schedule(**proxy_args) }

        assert_equal "Proxy error", error.message
      end
    end
  end

  describe ".cancel" do
    let(:cancel_calls) { [] }

    let(:proxy_args) { { key1: "value1", key2: "value2" } }
    let(:expected_result) { { wrapped_message: "message" } }

    before do
      Karafka::Pro::ScheduledMessages::Proxy
        .stubs(:cancel)
        .with { |*args| cancel_calls << args }
        .returns(expected_result)
    end

    it "delegates to Proxy.cancel with the correct arguments" do
      result = described_class.cancel(**proxy_args)
      assert_equal [[proxy_args]], cancel_calls
      assert_equal expected_result, result
    end

    it "returns the result from Proxy.cancel" do
      result = described_class.cancel(**proxy_args)
      assert_equal expected_result, result
    end

    context "when Proxy.cancel raises an error" do
      before do
        Karafka::Pro::ScheduledMessages::Proxy.stubs(:cancel).raises(StandardError, "Proxy error")
      end

      it "raises the same error" do
        error = assert_raises(StandardError) { described_class.cancel(**proxy_args) }

        assert_equal "Proxy error", error.message
      end
    end
  end
end
