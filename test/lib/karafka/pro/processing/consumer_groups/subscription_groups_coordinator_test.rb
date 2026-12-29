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
  let(:lock_async_calls) { [] }
  let(:unlock_async_calls) { [] }

  let(:coordinator) { described_class.instance }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:lock_id) { "lock_id" }
  let(:jobs_queue) { Karafka::Pro::Processing::ConsumerGroups::JobsQueue.new }

  before do
    coordinator.stubs(:jobs_queue).returns(jobs_queue)
    jobs_queue.stubs(:lock_async).with { |*args| lock_async_calls << args }
    jobs_queue.stubs(:unlock_async).with { |*args| unlock_async_calls << args }
  end

  describe "#pause" do
    let(:kwargs) { { timeout: 10_000 } }

    it "calls lock_async on the jobs queue with the correct parameters" do
      coordinator.pause(subscription_group, lock_id, **kwargs)

      assert_equal [[subscription_group.id, lock_id, { **kwargs }]], lock_async_calls
    end

    context "without lock_id" do
      it "still calls lock_async with correct parameters, excluding lock_id" do
        coordinator.pause(subscription_group, nil, **kwargs)

        assert_equal [[subscription_group.id, nil, { **kwargs }]], lock_async_calls
      end
    end
  end

  describe "#resume" do
    it "calls unlock_async on the jobs queue with the correct parameters" do
      coordinator.resume(subscription_group, lock_id)

      assert_equal [[subscription_group.id, lock_id]], unlock_async_calls
    end

    context "without lock_id" do
      it "still calls unlock_async with correct parameters, excluding lock_id" do
        coordinator.resume(subscription_group, nil)

        assert_equal [[subscription_group.id, nil]], unlock_async_calls
      end
    end
  end
end
