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
      periodic_job: {
        active: true,
        interval: 2_500,
        during_pause: true,
        during_retry: true,
        materialized: true
      }
    }
  end

  context "when config is valid" do
    it { assert_predicate check, :success? }
  end

  context "when active flag is not boolean" do
    before { config[:periodic_job][:active] = rand }

    it { refute_predicate check, :success? }
  end

  context "when during_pause flag is not boolean" do
    before { config[:periodic_job][:during_pause] = rand }

    it { refute_predicate check, :success? }
  end

  context "when during_retry flag is not boolean" do
    before { config[:periodic_job][:during_retry] = rand }

    it { refute_predicate check, :success? }
  end

  context "when interval is not integer" do
    before { config[:periodic_job][:interval] = 1.4 }

    it { refute_predicate check, :success? }
  end

  context "when interval is less than 100ms" do
    before { config[:periodic_job][:interval] = 99 }

    it { refute_predicate check, :success? }
  end
end
