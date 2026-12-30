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
  let(:compensate) { compensator.call(statistics) }

  let(:compensator) { described_class.new }
  let(:client_name) { SecureRandom.hex(6) }
  let(:registry) { Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Registry.instance }

  let(:partition_stats) do
    {
      "lo_offset" => 0,
      "hi_offset" => 10,
      "ls_offset" => 10,
      "committed_offset" => 5,
      "stored_offset" => 5,
      "consumer_lag" => 5,
      "consumer_lag_stored" => 5
    }
  end

  let(:statistics) do
    {
      "name" => client_name,
      "topics" => {
        "topic" => {
          "partitions" => { "0" => partition_stats }
        }
      }
    }
  end

  after { registry.evict(client_name) }

  context "when there is no refreshed data for a given client" do
    it "does not change any of the values" do
      compensate

      assert_equal 5, partition_stats["consumer_lag"]
      assert_equal 10, partition_stats["ls_offset"]
    end
  end

  context "when refreshed end offset is newer than the statistics one" do
    before { registry.update(client_name, { "topic" => { 0 => 95 } }) }

    it "compensates offsets and lags derived from the statistics own committed and stored" do
      compensate

      assert_equal 95, partition_stats["ls_offset"]
      assert_equal 95, partition_stats["hi_offset"]
      assert_equal 5, partition_stats["committed_offset"]
      assert_equal 90, partition_stats["consumer_lag"]
      assert_equal 90, partition_stats["consumer_lag_stored"]
    end
  end

  context "when refreshed end offset is between the statistics ls and hi offsets" do
    before do
      partition_stats["hi_offset"] = 20

      registry.update(client_name, { "topic" => { 0 => 15 } })
    end

    it "compensates the ls offset and lags without lowering the high watermark" do
      compensate

      assert_equal 15, partition_stats["ls_offset"]
      assert_equal 20, partition_stats["hi_offset"]
      assert_equal 10, partition_stats["consumer_lag"]
    end
  end

  context "when refreshed end offset equals the one from the statistics" do
    before { registry.update(client_name, { "topic" => { 0 => 10 } }) }

    it "does not change anything as there is no new data in the topic" do
      compensate

      assert_equal 5, partition_stats["consumer_lag"]
      assert_equal 10, partition_stats["ls_offset"]
    end
  end

  context "when refreshed end offset is lower than the one from the statistics" do
    before { registry.update(client_name, { "topic" => { 0 => 8 } }) }

    it "does not change anything as the statistics are more fresh" do
      compensate

      assert_equal 10, partition_stats["ls_offset"]
      assert_equal 5, partition_stats["consumer_lag"]
    end
  end

  context "when the statistics committed offset is negative" do
    before do
      partition_stats["committed_offset"] = -1_001

      registry.update(client_name, { "topic" => { 0 => 95 } })
    end

    it "compensates offsets but leaves the committed based lag untouched" do
      compensate

      assert_equal 95, partition_stats["ls_offset"]
      assert_equal(-1_001, partition_stats["committed_offset"])
      assert_equal 5, partition_stats["consumer_lag"]
      assert_equal 90, partition_stats["consumer_lag_stored"]
    end
  end

  context "when stored offset is -1" do
    before do
      partition_stats["stored_offset"] = -1

      registry.update(client_name, { "topic" => { 0 => 95 } })
    end

    it "does not compensate the stored based lag" do
      compensate

      assert_equal 5, partition_stats["consumer_lag_stored"]
    end
  end

  context "when refreshed data references a partition absent in statistics" do
    before { registry.update(client_name, { "topic" => { 5 => 95 } }) }

    it "does not raise nor change anything" do
      compensate
      assert_equal 5, partition_stats["consumer_lag"]
    end
  end
end
