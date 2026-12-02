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
  subject(:action) { described_class.new(admin: admin) }

  let(:admin) { instance_double(Karafka::Pro::Actions::ReadOnlyAdmin) }
  let(:lags) do
    {
      "cg" => {
        "b" => { 0 => { offset: 5, lag: 1 } },
        "a" => { 1 => { offset: -1, lag: -1 }, 0 => { offset: 3, lag: 0 } }
      }
    }
  end
  let(:routes) do
    [
      Struct.new(:id, :topics).new("cg", [Struct.new(:name).new("a"), Struct.new(:name).new("b")]),
      Struct.new(:id, :topics).new("other", [Struct.new(:name).new("a")])
    ]
  end

  let(:member) { { member_id: "m1", client_id: "c1", host: "/1.2.3.4" } }
  let(:described) do
    [{ group_id: "cg", state: :stable, members: [member.merge(assignment: { "a" => [0] })] }]
  end
  let(:cluster_groups) { [{ group_id: "cg", state: :stable }] }
  let(:committed) { {} }

  before do
    allow(Karafka::App.routes).to receive(:consumer_groups).and_return(routes)
    allow(admin).to receive_messages(
      read_lags_with_offsets: lags,
      list_consumer_groups: cluster_groups,
      describe_consumer_groups: described,
      read_committed_offsets: committed
    )
  end

  it "expect to return rows sorted by consumer group, topic and partition with live state" do
    expect(action.call.rows).to eq(
      [
        {
          consumer_group_id: "cg", consumer_group_state: "stable", topic: "a", partition: 0,
          offset_committed: 3, lag_committed: 0, member: member
        },
        {
          consumer_group_id: "cg", consumer_group_state: "stable", topic: "a", partition: 1,
          offset_committed: -1, lag_committed: -1, member: nil
        },
        {
          consumer_group_id: "cg", consumer_group_state: "stable", topic: "b", partition: 0,
          offset_committed: 5, lag_committed: 1, member: nil
        }
      ]
    )
  end

  it "expect to describe only the consumer groups with lags" do
    action.call

    expect(admin).to have_received(:describe_consumer_groups).with(%w[cg])
  end

  it "expect to query all routed consumer groups by default" do
    action.call

    expect(admin).to have_received(:read_lags_with_offsets).with("cg" => %w[a b], "other" => %w[a])
    expect(admin).not_to have_received(:read_committed_offsets)
  end

  context "when the cluster has consumer groups that are not routed" do
    let(:cluster_groups) { [{ group_id: "cg", state: :stable }, { group_id: "ext", state: :empty }] }
    let(:committed) { { "ext" => { "x" => { 1 => 4 }, "a" => { 0 => 2 }, "gone" => { 0 => 1 } } } }
    let(:metadata) do
      Struct.new(:topics).new(
        [
          { topic_name: "x", partition_count: 2 },
          { topic_name: "a", partition_count: 1 }
        ]
      )
    end
    let(:described) do
      [
        { group_id: "cg", state: :stable, members: [] },
        { group_id: "ext", state: :empty, members: [] }
      ]
    end

    before do
      allow(admin).to receive_messages(
        cluster_info: metadata,
        read_latest_offsets: { "x" => { 0 => 3, 1 => 10 }, "a" => { 0 => 5 } }
      )
    end

    it "expect to read lags of the routed ones only through Admin lags" do
      action.call

      expect(admin).to have_received(:read_lags_with_offsets).with("cg" => %w[a b], "other" => %w[a])
    end

    it "expect to reuse their committed offsets with one read of the latest offsets" do
      action.call

      expect(admin).to have_received(:read_committed_offsets).once.with(%w[ext])
      expect(admin).to have_received(:read_latest_offsets).once.with("x" => [0, 1], "a" => [0])
    end

    it "expect to compute their lags, mark partitions without an offset with -1 and skip deleted topics" do
      rows = action.call.rows.select { |row| row[:consumer_group_id] == "ext" }

      expect(rows.map { |row| row.values_at(:topic, :partition, :offset_committed, :lag_committed) })
        .to eq([["a", 0, 2, 3], ["x", 0, -1, -1], ["x", 1, 4, 6]])
      expect(rows.map { |row| row[:consumer_group_state] }.uniq).to eq(["empty"])
    end

    it "expect to limit them to a topic" do
      rows = action.call(topic_name: "x").rows

      expect(admin).not_to have_received(:read_lags_with_offsets)
      expect(admin).to have_received(:read_latest_offsets).with("x" => [0, 1])
      expect(rows.map { |row| row.values_at(:consumer_group_id, :topic, :partition) })
        .to eq([["ext", "x", 0], ["ext", "x", 1]])
    end

    it "expect to query one of them by id without listing the consumer groups" do
      rows = action.call(consumer_group_id: "ext").rows

      expect(admin).not_to have_received(:list_consumer_groups)
      expect(admin).not_to have_received(:read_lags_with_offsets)
      expect(rows.map { |row| row[:consumer_group_id] }.uniq).to eq(%w[ext])
    end

    it "expect not to read the latest offsets when none of their topics exist" do
      allow(admin).to receive(:read_committed_offsets).and_return("ext" => { "gone" => { 0 => 1 } })

      action.call(consumer_group_id: "ext")

      expect(admin).not_to have_received(:read_latest_offsets)
    end
  end

  it "expect to limit to a consumer group" do
    action.call(consumer_group_id: "other")

    expect(admin).to have_received(:read_lags_with_offsets).with("other" => %w[a])
  end

  it "expect to limit to a topic" do
    action.call(topic_name: "b")

    expect(admin).to have_received(:read_lags_with_offsets).with("cg" => %w[b])
  end

  it "expect to query a consumer group and topic that are not routed" do
    action.call(consumer_group_id: "external", topic_name: "x")

    expect(admin).to have_received(:read_lags_with_offsets).with("external" => %w[x])
  end

  context "when the filters match nothing" do
    it "expect not to fall back to all the routed consumer groups for an unknown group" do
      expect(action.call(consumer_group_id: "external").rows).to eq([])
      expect(admin).not_to have_received(:read_lags_with_offsets)
      expect(admin).to have_received(:read_committed_offsets).with(%w[external])
    end

    it "expect not to fall back to all the routed consumer groups for an unrouted topic" do
      expect(action.call(topic_name: "unrouted").rows).to eq([])
      expect(admin).not_to have_received(:read_lags_with_offsets)
    end

    it "expect not to fall back when nothing is routed or in the cluster" do
      allow(Karafka::App.routes).to receive(:consumer_groups).and_return([])
      allow(admin).to receive(:list_consumer_groups).and_return([])

      expect(action.call.rows).to eq([])
      expect(admin).not_to have_received(:read_lags_with_offsets)
    end
  end
end
