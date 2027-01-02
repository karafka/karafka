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
  let(:periodic_calls) { [] }
  let(:before_schedule_periodic_calls) { [] }

  let(:job) { described_class.new(executor) }

  let(:executor) { build(:processing_executor) }

  before do
    executor.stubs(:periodic).with { |*args| periodic_calls << args }
    job.call
  end

  it { assert_equal :tick, described_class.action }

  it { assert_equal executor.id, job.id }
  it { assert_equal executor.group_id, job.group_id }
  it { assert_same false, job.non_blocking? }

  it "expect to run periodic on the executor" do
    assert_equal 1, periodic_calls.size
  end

  describe "#before_schedule" do
    before do
      executor.stubs(:before_schedule_periodic).with { |*args| before_schedule_periodic_calls << args }
      job.before_schedule
    end

    it "expect to run before_schedule_periodic on the executor" do
      assert_equal 1, before_schedule_periodic_calls.size
    end
  end

  describe "#wrap" do
    let(:fresh_job) { described_class.new(executor) }
    let(:coordinator) { executor.coordinator }

    it "expect to release the job when user code prevented the call" do
      coordinator.increment(:periodic)
      executor.stubs(:wrap)
      fresh_job.wrap { fresh_job.call }

      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:periodic) }
    end

    it "expect to release the job and re-raise when user code raised" do
      coordinator.increment(:periodic)
      executor.stubs(:wrap).raises(StandardError, "user error")

      error = assert_raises(StandardError) { fresh_job.wrap { fresh_job.call } }

      assert_equal "user error", error.message
      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:periodic) }
    end

    it "expect to release the job and re-raise a non-standard error raised by user code" do
      coordinator.increment(:periodic)
      executor.stubs(:wrap).raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }

      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:periodic) }
    end

    it "expect not to release the job when the call did run" do
      coordinator.increment(:periodic)
      executor.stubs(:wrap).yields
      fresh_job.wrap { fresh_job.call }

      assert_equal 0, coordinator.decrement(:periodic)
    end

    it "expect not to release the job again when the call ran and raised" do
      coordinator.increment(:periodic)
      executor.stubs(:wrap).yields
      executor.stubs(:periodic).raises(NotImplementedError)

      assert_raises(NotImplementedError) { fresh_job.wrap { fresh_job.call } }

      assert_equal 0, coordinator.decrement(:periodic)
    end
  end
end
