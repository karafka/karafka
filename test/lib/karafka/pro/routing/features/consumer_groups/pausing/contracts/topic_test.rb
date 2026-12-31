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
  let(:check) { described_class.new.call(config) }

  let(:config) do
    {
      pause: {
        active: true,
        timeout: 100,
        max_timeout: 200,
        with_exponential_backoff: false
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when pause.active is not boolean" do
    before { config[:pause][:active] = "true" }

    it { refute_predicate check, :success? }
  end

  context "when pause.timeout is not int" do
    before { config[:pause][:timeout] = 1.2 }

    it { refute_predicate check, :success? }
  end

  context "when pause.timeout is less than or equal to 0" do
    before { config[:pause][:timeout] = 0 }

    it { refute_predicate check, :success? }
  end

  context "when pause.max_timeout is not int" do
    before { config[:pause][:max_timeout] = 1.2 }

    it { refute_predicate check, :success? }
  end

  context "when pause.max_timeout is less than or equal to 0" do
    before { config[:pause][:max_timeout] = -1 }

    it { refute_predicate check, :success? }
  end

  context "when pause.with_exponential_backoff is not boolean" do
    before { config[:pause][:with_exponential_backoff] = -1 }

    it { refute_predicate check, :success? }
  end

  context "when pause.max_timeout is less than pause.timeout" do
    before do
      config[:pause][:timeout] = 10
      config[:pause][:max_timeout] = 1
    end

    it { refute_predicate check, :success? }
  end
end
