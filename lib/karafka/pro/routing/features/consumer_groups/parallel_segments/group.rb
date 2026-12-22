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
          class ParallelSegments < Base
            # Parallel segments are defined on the consumer group (since it creates many), thus we
            # define them on the consumer group.
            # This module adds extra methods needed there to make it work
            module Group
              # This method sets up the extra instance variables to nil before calling
              # the parent class initializer. The explicit initialization
              # to nil is included as an optimization for Ruby's object shapes system,
              # which improves memory layout and access performance.
              def initialize(...)
                @segment_id = nil
                @segment_origin = nil
                super
              end

              # @return [Config] parallel segments config
              def parallel_segments
                # We initialize it as disabled if not configured by the user
                public_send(:parallel_segments=, count: 1)
              end

              # Allows setting parallel segments configuration
              #
              # @param count [Integer] number of parallel segments (number of parallel consumer
              #   groups that will be created)
              # @param partitioner [nil, #call] nil or callable partitioner
              # @param reducer [nil, #call] reducer for parallel key. It allows for using a custom
              #   reducer to achieve enhanced parallelization when the default reducer is not
              #   enough.
              # @param merge_key [String] key used to build the parallel segment consumer groups
              #
              # @note This method is an assignor but the API is actually via the
              #   `#parallel_segments` method. Our `Routing::Proxy` normalizes that the way we want
              #   to have it exposed for the end users.
              def parallel_segments=(
                count: 1,
                partitioner: nil,
                reducer: nil,
                merge_key: "-parallel-"
              )
                @parallel_segments ||= Config.new(
                  active: count > 1,
                  count: count,
                  partitioner: partitioner,
                  reducer: reducer || ->(parallel_key) { parallel_key.to_s.sum % count },
                  merge_key: merge_key
                )
              end

              # @return [Boolean] are parallel segments active
              def parallel_segments?
                parallel_segments.active?
              end

              # Saves the origin consumer group name and the id of a given parallel segment
              #
              # @param origin [String] name of the consumer group from which the segment was built
              # @param id [Integer] id of the given segment
              #
              # @private
              #
              # @note The segment name alone is ambiguous when the merge key contains only digits:
              #   with key `"1"`, the origin `"app"` with id `11` and the origin `"app1"` with id
              #   `1` both build `"app111"`, so the id and the origin cannot be recovered from it.
              def assign_segment(origin, id)
                @segment_origin = origin
                @segment_id = id
              end

              # @return [Integer] id of the segment (0 or bigger) or -1 when this consumer group
              #   is not a parallel segment
              def segment_id
                @segment_id || -1
              end

              # @return [String] original segment consumer group name
              def segment_origin
                @segment_origin || name
              end

              # @return [Hash] consumer group setup with the parallel segments definition in it
              def to_h
                super.merge(
                  parallel_segments: parallel_segments.to_h.merge(
                    segment_id: segment_id
                  )
                ).freeze
              end
            end
          end
        end
      end
    end
  end
end
