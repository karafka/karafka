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

module Karafka
  module Pro
    module Cli
      class ParallelSegments < Karafka::Cli::Base
        # Parallel Segments CLI sub-help
        class Help
          # Displays help information for all available parallel segments commands
          def call
            puts <<~HELP
              Karafka parallel_segments commands:
                distribute  # Distributes offsets from the origin consumer group to its parallel segments groups
                collapse    # Collapses parallel segments offsets back onto the origin consumer group
                reset       # Collapses parallel segments offsets back onto the origin group and re-distributes them
                help        # Describes available parallel segments commands

              Options:
                --groups  # Names of consumer groups to operate on. All if not provided
                --force   # distribute: overwrite existing segment offsets; collapse: use the lowest when segments differ

              Examples:
                karafka parallel_segments distribute
                karafka parallel_segments collapse
                karafka parallel_segments reset --force
                karafka parallel_segments distribute --groups group1,group2
                karafka parallel_segments help

              Note: Running without an action runs distribute, which writes consumer group offsets.
                    reset needs --force once the segments already have offsets, or the distribute step fails.
            HELP
          end
        end
      end
    end
  end
end
