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
  let(:before_schedule_consume_calls) { [] }

  let(:job) { described_class.new(executor, messages) }

  let(:executor) { build(:processing_executor) }
  let(:messages) { [rand] }
  let(:time_now) { Time.now }

  it { assert_equal :consume, described_class.action }

  it { assert_same true, job.non_blocking? }
  it { assert_operator described_class, :<, Karafka::Processing::ConsumerGroups::Jobs::Consume }

  describe "#before_schedule_consume" do
    before do
      # Read before the stub, as it uses the stubbed method
      time_now
      Time.stubs(:now).returns(time_now)
      executor.stubs(:before_schedule_consume).with { |*args| before_schedule_consume_calls << args }
    end

    it "expect to run before_schedule_consume on the executor with time and messages" do
      job.before_schedule
      assert_equal [[messages]], before_schedule_consume_calls
    end
  end
end
