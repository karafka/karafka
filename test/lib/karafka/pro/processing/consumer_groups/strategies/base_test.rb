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
  let(:runner) do
    mod = described_class

    klass = Class.new do
      include mod
    end

    klass.new
  end

  describe "#handle_before_schedule_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_consume } }
  end

  describe "#handle_before_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_before_consume } }
  end

  describe "#handle_after_consume" do
    it { assert_raises(NotImplementedError) { runner.handle_after_consume } }
  end

  describe "#handle_before_schedule_revoked" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_revoked } }
  end

  describe "#handle_revoked" do
    it { assert_raises(NotImplementedError) { runner.handle_revoked } }
  end

  describe "#handle_before_schedule_shutdown" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_shutdown } }
  end

  describe "#handle_shutdown" do
    it { assert_raises(NotImplementedError) { runner.handle_shutdown } }
  end

  describe "#handle_before_schedule_idle" do
    it { assert_raises(NotImplementedError) { runner.handle_before_schedule_idle } }
  end

  describe "#handle_idle" do
    it { assert_raises(NotImplementedError) { runner.handle_idle } }
  end
end
