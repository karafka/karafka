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
    module Processing
      module ConsumerGroups
        # Pro jobs
        module Jobs
          # Job that represents a "ticking" work. Work that we run periodically for the Periodics
          # enabled topics.
          class Periodic < Karafka::Processing::Jobs::Base
            self.action = :tick

            # @param executor [Karafka::Pro::Processing::ConsumerGroups::Executor] pro executor that
            #   is suppose to run a given job
            def initialize(executor)
              @executor = executor
              @called = false
              super()
            end

            # Code executed before we schedule this job
            def before_schedule
              executor.before_schedule_periodic
            end

            # Releases the job also when user code prevented `#call`. Otherwise the count would stay
            # above zero, the partition would look active and never `#tick` again
            def wrap(&)
              super
            ensure
              executor.coordinator.decrement(:periodic) unless @called
            end

            # Runs the executor periodic action
            def call
              @called = true
              executor.periodic
            end
          end
        end
      end
    end
  end
end
