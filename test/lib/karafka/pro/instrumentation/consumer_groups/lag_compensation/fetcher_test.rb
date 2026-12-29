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
  let(:read_partition_offsets_calls) { [] }

  let(:fetched) { fetcher.call(client, paused) }

  let(:fetcher) { described_class.new }
  let(:paused) { { "topic" => [0, 1] } }
  let(:client) { stub.responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client) }

  before do
    calls = read_partition_offsets_calls
    client.define_singleton_method(:read_partition_offsets) do |request|
      calls << [request]

      request.flat_map do |topic, specs|
        specs.map do |spec|
          { topic: topic, partition: spec[:partition], offset: 90 + spec[:partition] }
        end
      end
    end
  end

  it "fetches end offsets of all the requested partitions" do
    assert_equal({ "topic" => { 0 => 90, 1 => 91 } }, fetched)
  end

  it "requests only the end offsets of the paused partitions" do
    fetched

    expected = {
      "topic" => [
        { partition: 0, offset: :latest },
        { partition: 1, offset: :latest }
      ]
    }

    assert_equal [[expected]], read_partition_offsets_calls
  end

  it "resolves all the partitions with a single batched query" do
    fetched

    assert_equal 1, read_partition_offsets_calls.size
  end

  context "when there is nothing paused" do
    let(:paused) { {} }

    it { assert_equal({}, fetched) }

    it "does not reach out to Kafka at all" do
      fetched

      assert_equal [], read_partition_offsets_calls
    end
  end
end
