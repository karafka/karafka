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
  let(:admin) { described_class.new }
  let(:read_partition_offsets_calls) { [] }

  it "expect to expose only reading methods" do
    expected = %i[
      describe_cluster
      cluster_info
      read_watermark_offsets
      describe_topic_configs
      read_topic
      list_consumer_groups
      describe_consumer_groups
      read_committed_offsets
      read_latest_offsets
      read_lags_with_offsets
    ]

    assert_equal expected.sort, described_class.public_instance_methods(false).sort
  end

  it "expect to describe the cluster" do
    refute_empty admin.describe_cluster[:brokers]
  end

  it "expect to read cluster metadata" do
    assert_kind_of Array, admin.cluster_info.topics
  end

  context "with an existing topic" do
    let(:topic_name) { generate_topic_name }

    before { Karafka::Admin.create_topic(topic_name, 1, 1) }

    it { assert_equal({ topic_name => { 0 => [0, 0] } }, admin.read_watermark_offsets(topic_name => [0])) }
    it { assert_includes admin.describe_topic_configs(topic_name).map(&:name), "retention.ms" }

    context "with messages" do
      before { Karafka::App.producer.produce_many_sync(%w[a b c].map { |p| { topic: topic_name, payload: p } }) }

      it { assert_equal %w[b c], admin.read_topic(topic_name, 0, 2, -1).map(&:raw_payload) }
      it { assert_equal %w[a], admin.read_topic(topic_name, 0, 1, 0).map(&:raw_payload) }
      it { assert_equal({ topic_name => { 0 => 3 } }, admin.read_latest_offsets(topic_name => [0])) }
    end
  end

  it "expect to list, describe and read committed offsets of consumer groups" do
    group_id = SecureRandom.uuid

    assert_kind_of Array, admin.list_consumer_groups
    assert_equal :dead, admin.describe_consumer_groups([group_id]).first[:state]
    assert_equal({ group_id => {} }, admin.read_committed_offsets([group_id]))
  end

  it "expect to read the latest offsets with the configured isolation level" do
    Karafka::Admin.stubs(:read_partition_offsets).with { |*args| read_partition_offsets_calls << args }.returns([])

    admin.read_latest_offsets("t" => [0, 1])

    expected = [
      { "t" => [{ partition: 0, offset: :latest }, { partition: 1, offset: :latest }] },
      { isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED }
    ]

    assert_equal [expected], read_partition_offsets_calls
  end

  context "when the isolation level is read_uncommitted" do
    let(:original_kafka) { Karafka::App.config.kafka.dup }

    before do
      original_kafka
      Karafka::App.config.kafka[:"isolation.level"] = "read_uncommitted"
      Karafka::Admin.stubs(:read_partition_offsets).with { |*args| read_partition_offsets_calls << args }.returns([])
    end

    after { Karafka::App.config.kafka.replace(original_kafka) }

    it "expect to read the latest offsets with it" do
      admin.read_latest_offsets("t" => [0])

      expected = [
        { "t" => [{ partition: 0, offset: :latest }] },
        { isolation_level: Karafka::Admin::IsolationLevels::READ_UNCOMMITTED }
      ]

      assert_equal [expected], read_partition_offsets_calls
    end
  end

  it "expect to read lags without changing routing activity filters" do
    calls = []
    Karafka::Admin.stubs(:read_lags_with_offsets).with { |*args| calls << args }.returns({})

    admin.read_lags_with_offsets("cg" => ["t"])

    assert_equal [[{ "cg" => ["t"] }, { active_topics_only: false }]], calls
  end
end
