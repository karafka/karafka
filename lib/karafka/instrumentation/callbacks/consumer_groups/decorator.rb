# frozen_string_literal: true

module Karafka
  module Instrumentation
    module Callbacks
      module ConsumerGroups
        # Default statistics decorator used for consumer group statistics decoration.
        #
        # This is a thin subclass (rather than referencing
        # `Karafka::Core::Monitoring::StatisticsDecorator` directly) so it can be swapped out via
        # `config.internal.statistics.consumer_groups.decorator_class` for a custom decorator (for
        # example one that also enriches or corrects specific statistics values) without having to
        # alter the callback that uses it.
        class Decorator < Karafka::Core::Monitoring::StatisticsDecorator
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
