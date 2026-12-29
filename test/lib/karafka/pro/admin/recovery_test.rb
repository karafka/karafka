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
  let(:recovery) { described_class }

  let(:group_id) { SecureRandom.uuid }
  let(:topic) { generate_topic_name }

  before do
    Karafka::Admin.create_topic(topic, 2, 1)
    # The broker creates `__consumer_offsets` on the first use of a consumer group
    Karafka::Admin::ConsumerGroups.seek(SecureRandom.uuid, { topic => { 0 => 0 } })
  end

  describe ".read_committed_offsets" do
    context "when consumer group has no committed offsets" do
      it { assert_equal({}, recovery.read_committed_offsets(group_id)) }
    end

    context "when consumer group has committed offsets for multiple topics and partitions" do
      let(:topic2) { generate_topic_name }

      let(:offsets) do
        {
          topic => { 0 => 100, 1 => 200 },
          topic2 => { 0 => 50 }
        }
      end

      before do
        Karafka::Admin.create_topic(topic2, 1, 1)
        Karafka::Admin::ConsumerGroups.seek(group_id, offsets)
      end

      it "returns committed offsets grouped by topic and partition" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal({ 0 => 100, 1 => 200 }, result[topic])
        assert_equal({ 0 => 50 }, result[topic2])
      end

      it "returns topics sorted alphabetically" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal result.keys.sort, result.keys
      end

      it "returns partitions sorted numerically within each topic" do
        result = recovery.read_committed_offsets(group_id)

        result.each_value do |partitions|
          assert_equal partitions.keys.sort, partitions.keys
        end
      end
    end

    context "when offsets are committed multiple times for the same partition" do
      before do
        Karafka::Admin::ConsumerGroups.seek(group_id, { topic => { 0 => 100 } })
        Karafka::Admin::ConsumerGroups.seek(group_id, { topic => { 0 => 150 } })
      end

      it "keeps the latest offset (last write wins)" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal 150, result[topic][0]
      end
    end

    context "when offsets exist only for a single partition out of many" do
      before do
        Karafka::Admin::ConsumerGroups.seek(group_id, { topic => { 1 => 42 } })
      end

      it "returns only the partition that has committed offsets" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal({ 1 => 42 }, result[topic])
        assert_same false, result[topic].key?(0)
      end
    end

    context "when another consumer group has offsets for the same topic" do
      let(:other_group_id) { SecureRandom.uuid }

      before do
        Karafka::Admin::ConsumerGroups.seek(other_group_id, { topic => { 0 => 999 } })
        Karafka::Admin::ConsumerGroups.seek(group_id, { topic => { 0 => 10 } })
      end

      it "returns only offsets for the requested consumer group" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal 10, result[topic][0]
      end
    end

    context "when offset is 0" do
      before do
        Karafka::Admin::ConsumerGroups.seek(group_id, { topic => { 0 => 0 } })
      end

      it "returns zero offset correctly" do
        result = recovery.read_committed_offsets(group_id)
        assert_equal 0, result[topic][0]
      end
    end
  end

  describe ".offsets_partition_for" do
    let(:partition_count) { described_class.new.send(:offsets_partition_count) }

    it "returns a value within the partition range" do
      result = recovery.offsets_partition_for(group_id)
      assert_operator result, :>=, 0
      assert_operator result, :<, partition_count
    end

    it "is deterministic for the same consumer group id" do
      first_call = recovery.offsets_partition_for("my-group")
      second_call = recovery.offsets_partition_for("my-group")
      assert_equal second_call, first_call
    end

    it "returns 0 for an empty string (Java hashCode of empty string is 0)" do
      assert_equal 0, recovery.offsets_partition_for("")
    end

    it "matches Java hashCode for a single character" do
      # Java: "a".hashCode() = 97, abs(97) % partition_count
      assert_equal 97 % partition_count, recovery.offsets_partition_for("a")
    end

    it "matches Java hashCode for strings with positive hash" do
      # Java: "test".hashCode() = 3556498
      assert_equal 3_556_498 % partition_count, recovery.offsets_partition_for("test")
      # Java: "hello".hashCode() = 99162322
      assert_equal 99_162_322 % partition_count, recovery.offsets_partition_for("hello")
    end

    it "matches Java hashCode for strings with negative hash" do
      # Java: "polarbear".hashCode() = -441539598, abs = 441539598
      assert_equal 441_539_598 % partition_count, recovery.offsets_partition_for("polarbear")
      # Java: "my-app-group".hashCode() = -1350864654, abs = 1350864654
      assert_equal 1_350_864_654 % partition_count, recovery.offsets_partition_for("my-app-group")
    end

    it "produces different partitions for different consumer group ids" do
      partitions = %w[group-a group-b group-c group-d group-e].map do |g|
        recovery.offsets_partition_for(g)
      end

      assert_operator partitions.uniq.size, :>, 1
    end
  end

  describe ".coordinator_for" do
    it "returns a hash with partition, broker_id, and broker_host" do
      result = recovery.coordinator_for(group_id)
      assert_same true, result.key?(:partition)
      assert_same true, result.key?(:broker_id)
      assert_same true, result.key?(:broker_host)
    end

    it "returns the correct partition for the group" do
      result = recovery.coordinator_for(group_id)
      expected_partition = recovery.offsets_partition_for(group_id)
      assert_equal expected_partition, result[:partition]
    end

    it "returns a valid broker_id" do
      result = recovery.coordinator_for(group_id)
      assert_kind_of Integer, result[:broker_id]
    end

    it "returns a broker_host with host:port format" do
      result = recovery.coordinator_for(group_id)
      assert_match(/\A.+:\d+\z/, result[:broker_host])
    end
  end

  describe ".affected_groups" do
    context "when partition has consumer groups with committed offsets" do
      let(:group1) { SecureRandom.uuid }
      let(:group2) { SecureRandom.uuid }

      before do
        Karafka::Admin::ConsumerGroups.seek(group1, { topic => { 0 => 10 } })
        Karafka::Admin::ConsumerGroups.seek(group2, { topic => { 0 => 20 } })
      end

      it "discovers groups on their respective partition" do
        partition = recovery.offsets_partition_for(group1)
        result = recovery.affected_groups(partition)
        assert_includes result, group1
      end
    end

    context "when partition is out of range" do
      it "raises PartitionOutOfRangeError for negative partition" do
        error = assert_raises(described_class::Errors::PartitionOutOfRangeError) { recovery.affected_groups(-1) }

        assert_match(/out of range/, error.message)
      end

      it "raises PartitionOutOfRangeError for partition >= count" do
        partition_count = described_class.new.send(:offsets_partition_count)

        error = assert_raises(described_class::Errors::PartitionOutOfRangeError) { recovery.affected_groups(partition_count) }

        assert_match(/out of range/, error.message)
      end
    end

    it "returns a sorted array" do
      partition = recovery.offsets_partition_for(group_id)
      result = recovery.affected_groups(partition)
      assert_kind_of Array, result
      assert_equal result.sort, result
    end
  end

  describe ".affected_partitions" do
    it "returns an array of integers" do
      metadata = Karafka::Admin.cluster_info
      broker = metadata.brokers.first
      broker_id = broker.is_a?(Hash) ? (broker[:broker_id] || broker[:node_id]) : broker.node_id

      result = recovery.affected_partitions(broker_id)
      assert_kind_of Array, result
      result.each { |partition| assert_kind_of Integer, partition }
    end

    it "returns a sorted array" do
      metadata = Karafka::Admin.cluster_info
      broker = metadata.brokers.first
      broker_id = broker.is_a?(Hash) ? (broker[:broker_id] || broker[:node_id]) : broker.node_id

      result = recovery.affected_partitions(broker_id)
      assert_equal result.sort, result
    end

    it "returns an empty array for a non-existent broker" do
      result = recovery.affected_partitions(99999)
      assert_equal [], result
    end
  end

  describe "#offsets_partition_count" do
    it "returns the partition count from cluster metadata" do
      count = described_class.new.send(:offsets_partition_count)
      assert_kind_of Integer, count
      assert_operator count, :>, 0
    end
  end

  describe "Karafka::Admin::Recovery alias" do
    it { assert_equal described_class, Karafka::Admin::Recovery }
  end
end
