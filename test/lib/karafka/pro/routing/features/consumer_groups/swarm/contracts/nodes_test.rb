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
  let(:validation) { described_class.new.call(config) }

  let(:config) { { swarm: { nodes: nodes } } }

  context "when nodes is a range of nodes ids" do
    let(:nodes) { 0...3 }

    it { assert_predicate validation, :success? }
  end

  context "when nodes is a non-empty array of nodes ids" do
    let(:nodes) { [0, 1, 2] }

    it { assert_predicate validation, :success? }
  end

  context "when nodes is an empty array" do
    let(:nodes) { [] }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "non-empty"
    end
  end

  context "when nodes array contains not an integer" do
    let(:nodes) { [0, "1"] }

    it { refute_predicate validation, :success? }
  end

  context "when nodes is a hash with all nodes using arrays of partitions ids" do
    let(:nodes) { { 0 => [0, 1], 1 => [2, 3] } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes is a hash with all nodes using closed ranges of partitions ids" do
    let(:nodes) { { 0 => 0..1, 1 => 2..3 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash mixes empty arrays with ranges" do
    let(:nodes) { { 0 => [], 1 => 0..1 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash is empty" do
    let(:nodes) { {} }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash contains a non-integer node id" do
    let(:nodes) { { "0" => [1] } }

    it { refute_predicate validation, :success? }
  end

  context "when a node in the nodes hash uses an array of ranges" do
    let(:nodes) { { 0 => [0..1], 1 => [2..3] } }

    it { refute_predicate validation, :success? }
  end

  context "when a node in the nodes hash uses an open range" do
    let(:nodes) { { 0 => 0..1, 1 => 2.. } }

    it { refute_predicate validation, :success? }
  end

  context "when a node in the nodes hash uses a float range" do
    let(:nodes) { { 0 => 0..1, 1 => 2..Float::INFINITY } }

    it { refute_predicate validation, :success? }
  end

  context "when a node array in the nodes hash holds a partitions id that is not an integer" do
    let(:nodes) { { 0 => [0, "1"] } }

    it { refute_predicate validation, :success? }
  end

  context "when the nodes hash mixes an array with a range" do
    let(:nodes) { { 0 => 0..1, 1 => [2] } }

    it { refute_predicate validation, :success? }
  end
end
