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
  subject(:valid) { described_class.valid?(values) }

  context "when all nodes use arrays of partitions ids" do
    let(:values) { [[0, 1], [2, 3]] }

    it { expect(valid).to be(true) }
  end

  context "when all nodes use closed ranges of partitions ids" do
    let(:values) { [0..1, 2..3] }

    it { expect(valid).to be(true) }
  end

  context "when nodes mix empty arrays with ranges" do
    let(:values) { [[], 0..1] }

    it { expect(valid).to be(true) }
  end

  context "when a node uses an array of ranges" do
    let(:values) { [[0..1], [2..3]] }

    it { expect(valid).to be(false) }
  end

  context "when a node uses an open range" do
    let(:values) { [0..1, 2..] }

    it { expect(valid).to be(false) }
  end

  context "when a node uses a float range" do
    let(:values) { [0..1, 2..Float::INFINITY] }

    it { expect(valid).to be(false) }
  end

  context "when a node array holds a partitions id that is not an integer" do
    let(:values) { [[0, "1"]] }

    it { expect(valid).to be(false) }
  end

  context "when nodes mix an array with a range" do
    let(:values) { [0..1, [2]] }

    it { expect(valid).to be(false) }
  end
end
