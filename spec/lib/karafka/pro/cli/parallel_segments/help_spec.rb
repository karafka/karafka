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

RSpec.describe_current do
  subject(:help) { described_class.new }

  describe "#call" do
    it "prints every parallel segments action with a description" do
      expect { help.call }
        .to output(
          /^ +distribute +#.*\n +collapse +#.*\n +reset +#.*\n +help +#/
        ).to_stdout
    end

    it "prints the supported options" do
      expect { help.call }
        .to output(/^ +--groups +#.*\n +--force +#/).to_stdout
    end

    it "describes --force per action" do
      expect { help.call }
        .to output(/--force +#.*distribute.*overwrite.*collapse.*lowest/).to_stdout
    end

    it "lists example commands, including reset with --force and a --groups value" do
      expect { help.call }
        .to output(/^Examples:\n {2}karafka parallel_segments distribute\n/).to_stdout

      expect { help.call }
        .to output(%r{karafka parallel_segments reset --force\b}).to_stdout

      expect { help.call }
        .to output(%r{karafka parallel_segments distribute --groups group1,group2}).to_stdout
    end

    it "states that running without an action runs distribute, which writes offsets" do
      expect { help.call }
        .to output(
          /Running without an action runs distribute, which writes consumer group offsets/
        ).to_stdout
    end

    it "states that reset needs --force once the segments already have offsets" do
      expect { help.call }
        .to output(
          /reset needs --force once the segments already have offsets/
        ).to_stdout
    end
  end
end
