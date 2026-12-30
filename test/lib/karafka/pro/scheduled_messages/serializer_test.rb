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
  let(:tracker) { Karafka::Pro::ScheduledMessages::Tracker.new }
  let(:serializer) { described_class.new }
  let(:float_now) { rand }
  let(:current_time) { Time.now.to_i }

  before do
    serializer.stubs(:float_now).returns(float_now)
    # Read before the stub, as it uses the stubbed method
    frozen_time = Time.at(current_time)
    Time.stubs(:now).returns(frozen_time)
  end

  describe "#state" do
    it "merges tracker data with schema version and timestamp, then serializes and compresses" do
      expected_data = {
        schema_version: Karafka::Pro::ScheduledMessages::STATES_SCHEMA_VERSION,
        dispatched_at: float_now
      }.merge(tracker.to_h).to_json

      compressed_data = Zlib::Deflate.deflate(expected_data)

      assert_equal compressed_data, serializer.state(tracker)
    end

    context "with fresh tracker" do
      it { assert_kind_of String, serializer.state(tracker) }

      it "includes default tracker data in the serialized output" do
        result = serializer.state(tracker)
        decompressed = Zlib::Inflate.inflate(result)
        parsed = JSON.parse(decompressed)

        assert_equal "fresh", parsed["state"]
        assert_equal({ "low" => -1, "high" => -1 }, parsed["offsets"])
        assert_equal({}, parsed["daily"])
        assert_equal current_time, parsed["started_at"]
        assert_equal 0, parsed["reloads"]
      end
    end

    context "with configured tracker" do
      # Minitest reserves `message`
      let(:scheduled_message) do
        stub(
          offset: 100,
          headers: { "schedule_target_epoch" => current_time }
        ).responds_like_instance_of(Karafka::Messages::Message)
      end

      before do
        tracker.state = "active"
        tracker.today = 10
        tracker.offsets(scheduled_message)
        tracker.future(scheduled_message)
      end

      it "preserves all configured data in serialization" do
        result = serializer.state(tracker)
        decompressed = Zlib::Inflate.inflate(result)
        parsed = JSON.parse(decompressed)

        assert_equal "active", parsed["state"]
        assert_equal({ "low" => 100, "high" => 100 }, parsed["offsets"])
        assert_equal 11, parsed["daily"][Time.at(current_time).utc.to_date.to_s]
        assert_equal current_time, parsed["started_at"]
        assert_equal 0, parsed["reloads"]
      end
    end

    context "with multiple days tracked" do
      let(:today_message) do
        stub(headers: { "schedule_target_epoch" => current_time }).responds_like_instance_of(Karafka::Messages::Message)
      end
      let(:future_message) do
        stub(headers: { "schedule_target_epoch" => current_time + 86_400 }).responds_like_instance_of(Karafka::Messages::Message)
      end

      before do
        tracker.today = 5
        tracker.future(today_message)
        tracker.future(future_message)
      end

      it "includes multiple days in daily tracking" do
        result = serializer.state(tracker)
        decompressed = Zlib::Inflate.inflate(result)
        parsed = JSON.parse(decompressed)

        today_date = Time.at(current_time).utc.to_date.to_s
        future_date = Time.at(current_time + 86_400).utc.to_date.to_s

        assert_equal 6, parsed["daily"][today_date] # 5 + 1
        assert_equal 1, parsed["daily"][future_date]
      end
    end
  end
end
