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
    module Routing
      module Features
        module ConsumerGroups
          class InlineInsights < Base
            # Routing topic inline insights API
            module Topic
              # This method sets up the extra instance variable to nil before calling
              # the parent class initializer. The explicit initialization
              # to nil is included as an optimization for Ruby's object shapes system,
              # which improves memory layout and access performance.
              def initialize(...)
                @inline_insights = nil
                super
              end

              # @param active [Boolean] should inline insights be activated
              # @param required [Boolean] are the insights required to operate
              def inline_insights(active = -1, required: -1)
                # This weird style of checking allows us to activate inline insights in few ways:
                #   - inline_insights(true)
                #   - inline_insights(required: true)
                #   - inline_insights(required: false)
                #
                # In each of those cases inline insights will become active
                @inline_insights ||= begin
                  config = Config.new(
                    active: active == true || (active == -1 && required != -1),
                    required: required == true
                  )

                  if config.active? && config.required?
                    factory = lambda do |topic, partition|
                      Pro::Processing::ConsumerGroups::Filters::InlineInsightsDelayer.new(topic, partition)
                    end

                    filter(factory)
                    move_throttling_last
                  end

                  config
                end
              end
            end
          end
        end
      end
    end
  end
end
