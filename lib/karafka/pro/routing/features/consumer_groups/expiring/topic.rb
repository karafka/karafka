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
          class Expiring < Base
            # Topic expiring API extensions
            module Topic
              # This method sets up the extra instance variable to nil before calling
              # the parent class initializer. The explicit initialization
              # to nil is included as an optimization for Ruby's object shapes system,
              # which improves memory layout and access performance.
              def initialize(...)
                @expiring = nil
                super
              end

              # @param ttl [Integer, nil] maximum time in ms a message is considered alive
              # @param dispatch_to [String, nil] topic to which expired messages are forwarded.
              #   When not set, expired messages are dropped.
              def expiring(ttl = nil, dispatch_to: nil)
                # Those settings are used for validation
                @expiring ||= begin
                  config = Config.new(active: !ttl.nil?, ttl: ttl, dispatch_to: dispatch_to)

                  if config.active?
                    factory = lambda do |topic, partition|
                      Pro::Processing::ConsumerGroups::Filters::Expirer.new(
                        ttl,
                        topic,
                        partition,
                        dispatch_to
                      )
                    end

                    filter(factory)
                  end

                  config
                end
              end

              # Just an alias for nice API
              def expire_in(*, **)
                expiring(*, **)
              end

              # @return [Boolean] is a given job expiring
              def expiring?
                expiring.active?
              end

              # @return [Hash] topic with all its native configuration options plus expiring
              def to_h
                super.merge(
                  expiring: expiring.to_h
                ).freeze
              end
            end
          end
        end
      end
    end
  end
end
