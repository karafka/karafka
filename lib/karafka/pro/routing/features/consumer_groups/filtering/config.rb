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
          class Filtering < Base
            # Ordered stages in which the filters of the built-in features run. Each feature
            # declares only its own stage, so none of them needs to know about the others.
            STAGES = [
              :segment,     # parallel segments
              :eligibility, # expire_in, delay_by, required inline insights
              :limit        # throttle
            ].freeze

            # Filtering feature configuration
            Config = Struct.new(:factories, keyword_init: true) do
              # @param factories [Array<#call>] filters factories in the order they run
              def initialize(factories:)
                super
                # Not a struct member, so it does not end up in `#to_h`
                @stages = {}.compare_by_identity
              end

              # Adds a factory of a built-in feature right before the first factory from a later
              # stage or at the end if there is none. Already registered factories, including the
              # custom ones that have no stage, keep their order.
              #
              # @param factory [#call] callable that can produce new filters instances
              # @param stage [Symbol] one of the {STAGES}
              # @raise [Karafka::Errors::UnsupportedCaseError] when the stage is unknown
              def register(factory, stage)
                raise Karafka::Errors::UnsupportedCaseError, stage unless STAGES.include?(stage)

                later_stages = STAGES.drop(STAGES.index(stage) + 1)
                position = factories.index { |other| later_stages.include?(@stages[other]) }

                factories.insert(position || factories.size, factory)
                @stages[factory] = stage
              end

              # @return [Boolean] is this feature in use. Are any filters defined
              def active?
                !factories.empty?
              end

              # @param args [Array] arguments for each factory (the routing topic and the partition)
              # @return [Array<Object>] array of filters applicable to a topic partition
              def filters(*args)
                factories.map { |factory| factory.call(*args) }
              end

              # @return [Hash] this config hash
              def to_h
                super.merge(active: active?)
              end
            end
          end
        end
      end
    end
  end
end
