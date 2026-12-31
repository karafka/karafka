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
  let(:tracker) { described_class.new }
  let(:current_time) { Time.now.to_i }
  let(:today_date) { Time.at(current_time).utc.to_date.to_s }

  before do
    # Stubbing Time.now to have consistent test results
    # Read before the stub, as it uses the stubbed method
    frozen_time = Time.at(current_time)
    Time.stubs(:now).returns(frozen_time)
  end

  describe "#initialize" do
    it "initializes with an empty daily hash and current time" do
      assert_equal({}, tracker.to_h[:daily])
      assert_equal "fresh", tracker.to_h[:state]
    end
  end

  describe "#today=" do
    it "sets the count for the current day" do
      tracker.today = 5
      assert_equal 5, tracker.to_h[:daily][today_date]
    end
  end

  describe "#future" do
    # Minitest reserves `message`
    let(:scheduled_message) do
      stub(headers: { "schedule_target_epoch" => epoch }).responds_like_instance_of(Karafka::Messages::Message)
    end

    context "when tracking a message for today" do
      let(:epoch) { current_time }

      it "increases the count for the current day" do
        tracker.today = 5
        tracker.future(scheduled_message)
        assert_equal 6, tracker.to_h[:daily][today_date]
      end
    end

    context "when tracking a message for a future day" do
      let(:future_time) { Time.now.to_i + 86_400 } # One day in the future
      let(:future_date) { Time.at(future_time).utc.to_date.to_s }
      let(:epoch) { future_time }

      it "increases the count for the future day" do
        tracker.future(scheduled_message)
        assert_equal 1, tracker.to_h[:daily][future_date]
      end
    end

    context "when tracking a message for a past day" do
      let(:past_time) { Time.now.to_i - 86_400 } # One day in the past
      let(:past_date) { Time.at(past_time).utc.to_date.to_s }
      let(:epoch) { past_time }

      it "increases the count for the past day" do
        tracker.future(scheduled_message)
        assert_equal 1, tracker.to_h[:daily][past_date]
      end
    end
  end

  describe "#epoch_to_date" do
    it "converts an epoch to the correct date string" do
      epoch = Time.now.to_i
      date_string = Time.at(epoch).utc.to_date.to_s
      assert_equal date_string, tracker.send(:epoch_to_date, epoch)
    end
  end

  describe "#offsets" do
    let(:scheduled_message) do
      stub(offset: message_offset).responds_like_instance_of(Karafka::Messages::Message)
    end

    context "when tracking the first message" do
      let(:message_offset) { 100 }

      before { tracker.offsets(scheduled_message) }

      it { assert_equal 100, tracker.to_h[:offsets][:low] }
      it { assert_equal 100, tracker.to_h[:offsets][:high] }
    end

    context "when tracking subsequent messages" do
      let(:first_message) do
        stub(offset: 50).responds_like_instance_of(Karafka::Messages::Message)
      end
      let(:second_message) do
        stub(offset: 150).responds_like_instance_of(Karafka::Messages::Message)
      end

      before do
        tracker.offsets(first_message)
        tracker.offsets(second_message)
      end

      it { assert_equal 50, tracker.to_h[:offsets][:low] }
      it { assert_equal 150, tracker.to_h[:offsets][:high] }
    end

    context "when tracking messages with decreasing offsets" do
      let(:first_message) do
        stub(offset: 200).responds_like_instance_of(Karafka::Messages::Message)
      end
      let(:second_message) do
        stub(offset: 100).responds_like_instance_of(Karafka::Messages::Message)
      end

      before do
        tracker.offsets(first_message)
        tracker.offsets(second_message)
      end

      it { assert_equal 200, tracker.to_h[:offsets][:low] }
      it { assert_equal 100, tracker.to_h[:offsets][:high] }
    end
  end

  describe "#to_h" do
    it { assert_predicate tracker.to_h, :frozen? }
    it { assert_kind_of Hash, tracker.to_h }
    it { assert_kind_of Hash, tracker.to_h[:offsets] }
    it { assert_equal(-1, tracker.to_h[:offsets][:low]) }
    it { assert_equal(-1, tracker.to_h[:offsets][:high]) }
    it { assert_kind_of Hash, tracker.to_h[:daily] }
    it { assert_equal current_time, tracker.to_h[:started_at] }
    it { assert_equal 0, tracker.to_h[:reloads] }

    context "with updated state" do
      before { tracker.state = "running" }

      it { assert_equal "running", tracker.to_h[:state] }
    end

    context "when we set daily data" do
      before { tracker.today = 10 }

      it { assert_equal 10, tracker.to_h[:daily][today_date] }
    end

    context "when we track offsets" do
      let(:scheduled_message) do
        stub(offset: 42).responds_like_instance_of(Karafka::Messages::Message)
      end

      before { tracker.offsets(scheduled_message) }

      it { assert_equal 42, tracker.to_h[:offsets][:low] }
      it { assert_equal 42, tracker.to_h[:offsets][:high] }
    end

    context "when we encounter future messages" do
      let(:scheduled_message) do
        stub(headers: { "schedule_target_epoch" => current_time }).responds_like_instance_of(Karafka::Messages::Message)
      end

      before { tracker.future(scheduled_message) }

      it { assert_equal 1, tracker.to_h[:daily][today_date] }
    end

    context "when we update the state" do
      before { tracker.state = "active" }

      it { assert_equal "active", tracker.to_h[:state] }
    end
  end
end
