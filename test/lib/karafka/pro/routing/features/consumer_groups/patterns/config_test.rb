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
  let(:config) { described_class.new(type: type, active: active) }

  let(:type) { 1 }
  let(:active) { true }

  describe "#active?" do
    context "when active" do
      it { assert_same true, config.active? }
    end

    context "when not active" do
      let(:active) { false }

      it { assert_same false, config.active? }
    end
  end

  describe "types values" do
    context "when matcher" do
      let(:type) { :matcher }

      it { assert_same true, config.matcher? }
      it { assert_same false, config.discovered? }
      it { assert_same false, config.regular? }
    end

    context "when discovered" do
      let(:type) { :discovered }

      it { assert_same false, config.matcher? }
      it { assert_same true, config.discovered? }
      it { assert_same false, config.regular? }
    end

    context "when regular" do
      let(:type) { :regular }

      it { assert_same false, config.matcher? }
      it { assert_same false, config.discovered? }
      it { assert_same true, config.regular? }
    end
  end

  describe "#to_h" do
    it { assert_equal type, config.to_h[:type] }
    it { assert_same true, config.to_h[:active] }
  end
end
