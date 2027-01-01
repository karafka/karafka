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
  let(:help) { described_class.new }

  describe "#call" do
    it "prints every parallel segments action with a description" do
      output, = capture_io { help.call }

      assert_match(/^ +distribute +#.*\n +collapse +#.*\n +reset +#.*\n +help +#/, output)
    end

    it "prints the supported options" do
      output, = capture_io { help.call }

      assert_match(/^ +--groups +#.*\n +--force +#/, output)
    end

    it "describes --force per action" do
      output, = capture_io { help.call }

      assert_match(/--force +#.*distribute.*overwrite.*collapse.*lowest/, output)
    end

    it "lists example commands, including reset with --force and a --groups value" do
      output, = capture_io { help.call }

      assert_match(/^Examples:\n {2}karafka parallel_segments distribute\n/, output)
      assert_match(%r{karafka parallel_segments reset --force\b}, output)
      assert_match(%r{karafka parallel_segments distribute --groups group1,group2}, output)
    end

    it "states that running without an action runs distribute, which writes offsets" do
      output, = capture_io { help.call }

      assert_match(
        /Running without an action runs distribute, which writes consumer group offsets/,
        output
      )
    end

    it "states that reset needs --force once the segments already have offsets" do
      output, = capture_io { help.call }

      assert_match(/reset needs --force once the segments already have offsets/, output)
    end
  end
end
