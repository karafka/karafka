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
  let(:deserializer) { described_class.new }

  # Minitest reserves `metadata`
  let(:message_metadata) { stub(raw_headers: raw_headers).responds_like_instance_of(Karafka::Messages::Metadata) }

  context "when headers are valid" do
    let(:raw_headers) do
      {
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => "1679330400",
        "schedule_target_partition" => "3"
      }
    end

    it "converts schedule_target_epoch to an integer" do
      assert_kind_of Integer, deserializer.call(message_metadata)["schedule_target_epoch"]
      assert_equal 1_679_330_400, deserializer.call(message_metadata)["schedule_target_epoch"]
    end

    it "converts schedule_target_partition to an integer" do
      assert_kind_of Integer, deserializer.call(message_metadata)["schedule_target_partition"]
      assert_equal 3, deserializer.call(message_metadata)["schedule_target_partition"]
    end
  end

  context "when headers include tombstone events" do
    let(:raw_headers) do
      {
        "schedule_source_type" => "tombstone",
        "schedule_target_epoch" => "1679330400",
        "schedule_target_partition" => "3"
      }
    end

    it "converts schedule_target_epoch to an integer" do
      assert_kind_of Integer, deserializer.call(message_metadata)["schedule_target_epoch"]
      assert_equal 1_679_330_400, deserializer.call(message_metadata)["schedule_target_epoch"]
    end

    it "converts schedule_target_partition to an integer" do
      assert_kind_of Integer, deserializer.call(message_metadata)["schedule_target_partition"]
      assert_equal 3, deserializer.call(message_metadata)["schedule_target_partition"]
    end
  end

  context "when headers include cancel events" do
    let(:raw_headers) do
      {
        "schedule_source_type" => "cancel",
        "schedule_target_epoch" => "1679330400",
        "schedule_target_partition" => "3"
      }
    end

    it "does not convert any header fields" do
      assert_equal raw_headers, deserializer.call(message_metadata)
    end
  end

  context "when schedule_target_partition is missing" do
    let(:raw_headers) do
      {
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => "1679330400"
      }
    end

    it "does not add schedule_target_partition to the headers" do
      assert_same false, deserializer.call(message_metadata).key?("schedule_target_partition")
    end
  end

  context "when schedule_target_epoch is not a string" do
    let(:raw_headers) do
      {
        "schedule_source_type" => "schedule",
        "schedule_target_epoch" => 1_679_330_400
      }
    end

    it "does not change the value" do
      assert_equal 1_679_330_400, deserializer.call(message_metadata)["schedule_target_epoch"]
    end
  end
end
