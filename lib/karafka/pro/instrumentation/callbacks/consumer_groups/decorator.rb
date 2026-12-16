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
    module Instrumentation
      # Namespace for Pro instrumentation callbacks related components
      module Callbacks
        # Namespace for Pro consumer groups callbacks related components
        module ConsumerGroups
          # Pro statistics decorator for consumer groups. On top of the standard decoration
          # (deltas, freeze durations) it invokes Pro statistics enrichments, each encapsulated
          # in its own component with a `#call` entrypoint: currently the lag compensation of
          # long-paused partitions. It can also skip decorating the partitions this consumer does
          # not fetch (see #diff_partitions).
          class Decorator < Karafka::Instrumentation::Callbacks::ConsumerGroups::Decorator
            include Helpers::ConfigImporter.new(
              fetched_partitions_only: %i[internal statistics consumer_groups fetched_partitions_only]
            )

            # librdkafka `fetch_state` values of partitions this consumer does not fetch: `none`
            # (not assigned to this client, so owned by another group member) and `stopped`
            # (fetching stopped, e.g. during a revocation). Pausing never removes the decoration:
            # `rd_kafka_toppar_pause_resume` in `rdkafka_partition.c` only sets a flag on the
            # toppar and never changes the fetch state, so a paused partition keeps `active`.
            SKIP_FETCH_STATES = { "none" => true, "stopped" => true }.freeze

            private_constant :SKIP_FETCH_STATES

            def initialize
              super
              @lag_compensator = Pro::Instrumentation::ConsumerGroups::LagCompensation::Compensator.new
            end

            # @param statistics [Hash] raw librdkafka statistics
            # @return [Hash] decorated statistics with the Pro enrichments applied
            #
            # @note When the lag compensation is disabled, its refresher is not subscribed and
            #   the registry stays empty, so the compensation is a pass-through by itself
            def call(statistics)
              @lag_compensator.call(statistics)

              super
            end

            private

            # Skips the decoration of the partitions this consumer does not fetch (and of the
            # topic-level `-1` partition) when
            # `config.internal.statistics.consumer_groups.fetched_partitions_only` is on.
            # When it is off, decorates all partitions exactly as the base does.
            #
            # @param previous [Object] previous partitions hash of the given topic (can be nil)
            # @param partitions [Hash] partition id => partition stats hash
            # @param change_d [Integer] time delta in ms
            def diff_partitions(previous, partitions, change_d)
              return super unless fetched_partitions_only

              filled_previous = previous || EMPTY_HASH

              partitions.each_pair do |pid, partition|
                next if pid == "-1"
                # The base decorates numeric partitions-hash entries and ignores other non-Hash
                # values. Real librdkafka partition entries are always Hashes, so skipping
                # non-Hash ones here keeps the real output unchanged and avoids `diff_all`
                # raising on them.
                next unless partition.is_a?(Hash)
                next if SKIP_FETCH_STATES.key?(partition["fetch_state"])

                diff_all(filled_previous[pid], partition, change_d)
              end
            end
          end
        end
      end
    end
  end
end
