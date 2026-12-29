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
  let(:validation_result) { described_class.new.call(config) }

  context "with valid configurations" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 1 => true, 2 => true }
        },
        swarm: {
          active: false
        },
        patterns: {
          active: false
        }
      }
    end

    it "is expected to be successful" do
      assert_predicate validation_result, :success?
    end
  end

  context "when active is not a boolean" do
    let(:config) do
      {
        direct_assignments: {
          active: "true", # Invalid type
          partitions: { 1 => true }
        },
        swarm: {
          active: false
        },
        patterns: {
          active: false
        }
      }
    end

    it "is expected to fail" do
      refute_predicate validation_result, :success?
    end
  end

  context "when partitions are not exclusively integers mapping to true" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { "1" => true, 2 => false } # Invalid key type and value
        },
        swarm: {
          active: false
        },
        patterns: {
          active: false
        }
      }
    end

    it "is expected to fail" do
      refute_predicate validation_result, :success?
    end
  end

  context "when partitions are set to true" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: true
        },
        swarm: {
          active: false
        },
        patterns: {
          active: false
        }
      }
    end

    it "is expected to be successful" do
      assert_predicate validation_result, :success?
    end
  end

  context "when partitions is an empty hash" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: {} # Empty hash is not valid
        },
        swarm: {
          active: false
        },
        patterns: {
          active: false
        }
      }
    end

    it "is expected to fail" do
      refute_predicate validation_result, :success?
    end
  end

  context "when we assigned more partitions than allocated in swarm" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true, 3 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [0], 1 => [1] }
        },
        patterns: {
          active: false
        }
      }
    end

    it { refute_predicate validation_result, :success? }
  end

  context "when we allocated more partitions than assigned" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [0], 1 => [1, 2, 3] }
        },
        patterns: {
          active: false
        }
      }
    end

    it { refute_predicate validation_result, :success? }
  end

  context "when the same partition is assigned to more than one node (arrays)" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true, 3 => true, 4 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [0, 1, 2], 1 => [2, 3, 4] }
        },
        patterns: {
          active: false
        }
      }
    end

    it { refute_predicate validation_result, :success? }

    it "reports duplicated partitions" do
      assert_includes validation_result.errors[:direct_assignments], "more than once"
    end
  end

  context "when the same partition is assigned to more than one node (ranges)" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true, 3 => true, 4 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => 0..2, 1 => 2..4 }
        },
        patterns: {
          active: false
        }
      }
    end

    it { refute_predicate validation_result, :success? }

    it "reports duplicated partitions" do
      assert_includes validation_result.errors[:direct_assignments], "more than once"
    end
  end

  context "when the same partition is assigned to more than one node (ranges and an empty node)" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true, 3 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [], 1 => 0..2, 2 => 2..3 }
        },
        patterns: {
          active: false
        }
      }
    end

    it { refute_predicate validation_result, :success? }

    it "reports duplicated partitions" do
      assert_includes validation_result.errors[:direct_assignments], "more than once"
    end
  end

  context "when node partitions are an invalid shape the swarm rule rejects" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [0..2], 1 => [0..2] }
        },
        patterns: {
          active: false
        }
      }
    end

    it "is accepted, leaving the shape error to the swarm rule" do
      assert_predicate validation_result, :success?
    end
  end

  context "when node partitions mix an array with a range" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => 0..2, 1 => [2] }
        },
        patterns: {
          active: false
        }
      }
    end

    it "is accepted, leaving the shape error to the swarm rule" do
      assert_predicate validation_result, :success?
    end
  end

  context "when node partitions include ids that are not integers" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => [0, "1"], 1 => ["1"] }
        },
        patterns: {
          active: false
        }
      }
    end

    it "is accepted, leaving the shape error to the swarm rule" do
      assert_predicate validation_result, :success?
    end
  end

  context "when node partitions include an open range" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: { 0 => 0..2, 1 => 3.. }
        },
        patterns: {
          active: false
        }
      }
    end

    it "is accepted, leaving the shape error to the swarm rule" do
      assert_predicate validation_result, :success?
    end
  end

  context "when swarm nodes are a range of nodes ids" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: { 0 => true, 1 => true, 2 => true }
        },
        swarm: {
          active: true,
          nodes: 0..2
        },
        patterns: {
          active: false
        }
      }
    end

    it "is accepted because every node gets all the partitions" do
      assert_predicate validation_result, :success?
    end
  end

  context "when direct assignments are used with patterns" do
    let(:config) do
      {
        direct_assignments: {
          active: true,
          partitions: true
        },
        swarm: {
          active: false
        },
        patterns: {
          active: true
        }
      }
    end

    it "is expected to fail" do
      refute_predicate validation_result, :success?
    end
  end
end
