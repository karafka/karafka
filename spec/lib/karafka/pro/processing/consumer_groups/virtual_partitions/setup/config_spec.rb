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
  subject(:config) { described_class.config.estimator }

  it { expect(config.sample_size).to eq(10_000) }
  it { expect(config.distribution).to eq(:consistent) }
  it { expect(config.report_file).to eq("report.json") }
  it { expect(config.recommended_threshold).to eq(70) }
  it { expect(config.maybe_threshold).to eq(30) }

  it "has score weights that sum up to 100" do
    expect(config.score_weights.to_h).to eq(
      utilization: 10,
      parallelization: 70,
      balance: 10,
      stability: 10
    )
  end
end
