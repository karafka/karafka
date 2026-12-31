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

  let(:config) do
    {
      swarm: {
        active: true,
        nodes: nodes
      }
    }
  end

  context "when configuration is valid" do
    let(:nodes) { 0...Karafka::App.config.swarm.nodes }

    it "passes validation" do
      assert_predicate validation, :success?
    end
  end

  context "when active is not true" do
    let(:nodes) { 0...Karafka::App.config.swarm.nodes }

    before { config[:swarm][:active] = false }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes is not a Range or Array of Integers" do
    let(:nodes) { %w[invalid nodes] }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes array contains non-integer values" do
    let(:nodes) { [1, "two", 3] }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes array is empty" do
    let(:nodes) { [] }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "non-empty"
    end
  end

  context "when nodes hash is empty" do
    let(:nodes) { {} }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "non-empty"
    end
  end

  context "when nodes hash contains non-integer nodes" do
    let(:nodes) { { "test" => [1] } }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes hash contains non array partitions" do
    let(:nodes) { { 0 => "test" } }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes hash contains array partitions with invalid partitions" do
    let(:nodes) { { 0 => ["test"] } }

    it "fails validation" do
      refute_predicate validation, :success?
    end
  end

  context "when nodes hash contains array partitions with valid partitions" do
    let(:nodes) { { 0 => [0, 1] } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash contains array partitions with valid partitions range" do
    let(:nodes) { { 0 => 0..2 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash contains arrays of partitions ranges" do
    let(:nodes) { { 0 => [0..2], 1 => [3..4] } }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "arrays of partition ids"
    end
  end

  context "when nodes hash contains an array mixing partitions and ranges" do
    let(:nodes) { { 0 => [0, 1..2] } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash contains nested arrays of partitions" do
    let(:nodes) { { 0 => [[0, 1]], 1 => [[2, 3]] } }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "arrays of partition ids"
    end
  end

  context "when nodes hash contains an array with a nested array of partitions" do
    let(:nodes) { { 0 => [0, [1, 2]] } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash contains a beginless partitions range" do
    let(:nodes) { { 0 => ..2 } }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "closed ranges of partitions"
    end
  end

  context "when nodes hash contains an endless partitions range" do
    let(:nodes) { { 0 => 3.. } }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "closed ranges of partitions"
    end
  end

  context "when nodes hash contains an infinite partitions range" do
    let(:nodes) { { 0 => 0..Float::INFINITY } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash contains closed and open partitions ranges" do
    let(:nodes) { { 0 => 0..2, 1 => 3.. } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash mixes arrays and ranges of partitions" do
    let(:nodes) { { 0 => [0, 1], 1 => 2..3 } }

    it { refute_predicate validation, :success? }

    it "reports a nodes format error" do
      assert_includes validation.errors[:"swarm.nodes"], "all nodes use"
    end
  end

  context "when nodes hash uses ranges of partitions and an empty array" do
    let(:nodes) { { 0 => [], 1 => 0..4 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash contains unreachable node" do
    let(:nodes) { { 1_000 => [0, 1] } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash mixes a reachable node with an unreachable one (arrays)" do
    let(:nodes) { { 0 => [0, 1], 1_000 => [2, 3] } }

    it { refute_predicate validation, :success? }

    it "reports unreachable nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end

  context "when nodes hash mixes a reachable node with an unreachable one (ranges)" do
    let(:nodes) { { 0 => 0..1, 1_000 => 2..3 } }

    it { refute_predicate validation, :success? }

    it "reports unreachable nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end

  context "when nodes hash contains a negative node id with partitions" do
    let(:nodes) { { -1 => [0, 1] } }

    it { refute_predicate validation, :success? }

    it "reports unreachable nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end

  context "when nodes hash contains a negative node id beside a reachable one" do
    let(:nodes) { { -1 => [1], 0 => [0] } }

    it { refute_predicate validation, :success? }

    it "reports unreachable nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end

  context "when nodes hash contains only a negative node id with no partitions" do
    let(:nodes) { { -1 => [] } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash has an unreachable node with no partitions (array)" do
    let(:nodes) { { 0 => [0, 1, 2, 3], 1_000 => [] } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash has only unreachable nodes with no partitions" do
    let(:nodes) { { 1_000 => [] } }

    it { refute_predicate validation, :success? }
  end

  context "when nodes hash has an unreachable node with an empty range" do
    let(:nodes) { { 0 => 0..3, 1_000 => 3..2 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash has an unreachable node with an empty exclusive range" do
    let(:nodes) { { 0 => 0..3, 1_000 => 3...3 } }

    it { assert_predicate validation, :success? }
  end

  context "when nodes hash has an unreachable node with a one element range" do
    let(:nodes) { { 0 => 0..1, 1_000 => 2..2 } }

    it { refute_predicate validation, :success? }
  end

  context "when range of nodes does not match any existing node" do
    let(:nodes) { 100...200 }

    it "fails validation due to non-existent nodes" do
      refute_predicate validation, :success?
    end
  end

  context "with valid range fitting number of nodes" do
    let(:nodes) { 0...2 }

    it "passes validation" do
      assert_predicate validation, :success?
    end
  end

  context "with an infinite range" do
    let(:nodes) { 0...Float::INFINITY }

    it "passes validation" do
      assert_predicate validation, :success?
    end
  end

  context "with a beginless range" do
    let(:nodes) { ..1 }

    it { assert_predicate validation, :success? }
  end

  context "with a beginless range not matching any existing node" do
    let(:nodes) { ..-1 }

    it "fails validation due to non-existent nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end

  context "with an endless range" do
    let(:nodes) { 1.. }

    it { assert_predicate validation, :success? }
  end

  context "with an empty range" do
    let(:nodes) { 3..1 }

    it "fails validation due to non-existent nodes" do
      assert_includes validation.errors[:swarm_nodes], "unreachable"
    end
  end
end
