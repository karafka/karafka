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
  let(:job) { described_class.new(executor) }

  let(:executor) { build(:processing_executor) }

  it { assert_equal :eofed, described_class.action }

  it { assert_same true, job.non_blocking? }
  it { assert_operator described_class, :<, Karafka::Processing::ConsumerGroups::Jobs::Eofed }

  describe "#wrap" do
    let(:steps) { [] }
    let(:executor) do
      stub(wrap: nil, after_eofed: nil)
        .responds_like_instance_of(Karafka::Pro::Processing::ConsumerGroups::Executor)
    end

    before { executor.stubs(:after_eofed).with { steps << :after_eofed } }

    it "expect to run the wrapped code and then release the job" do
      executor.stubs(:wrap).with { |action| steps << action }.yields
      job.wrap { steps << :call }

      assert_equal %i[eofed call after_eofed], steps
    end

    it "expect to release the job when the code was not run" do
      job.wrap { steps << :call }

      assert_equal %i[after_eofed], steps
    end

    it "expect not to release the job in the coordinator as well" do
      coordinator = mock
      coordinator.expects(:decrement).never
      executor.stubs(:coordinator).returns(coordinator)
      job.wrap { steps << :call }

      assert_equal %i[after_eofed], steps
    end

    it "expect to release the job and raise when wrapping raised" do
      executor.stubs(:wrap).raises(StandardError)

      assert_raises(StandardError) { job.wrap { steps << :call } }
      assert_equal %i[after_eofed], steps
    end
  end
end
