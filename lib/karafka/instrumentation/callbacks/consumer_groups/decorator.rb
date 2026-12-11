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
            skip_unfetched_partitions: %i[internal statistics consumer_groups skip_unfetched_partitions]
          )

          # librdkafka `fetch_state` values of partitions this consumer does not fetch: `none`
          # (not assigned to this client, so owned by another group member) and `stopped`
          # (fetching stopped, e.g. during a revocation). A paused partition keeps `active`
          # because pausing only sets a flag on the toppar, so pausing never removes its
          # decoration.
          #
          # @see https://github.com/confluentinc/librdkafka/blob/master/src/rdkafka_partition.h#L303
          #   the fetch state enum. `rd_kafka_toppar_fetch_stopped` (rdkafka_partition.c:1855)
          #   sets `stopped`; `rd_kafka_toppar_pause_resume` (rdkafka_partition.c:2008) does
          #   not change the fetch state
          SKIP_FETCH_STATES = { "none" => true, "stopped" => true }.freeze

          private_constant :SKIP_FETCH_STATES

          private

          # Skips the decoration of the partitions this consumer does not fetch (and of the
          # topic-level `-1` partition) when
          # `config.internal.statistics.consumer_groups.skip_unfetched_partitions` is on.
          # When it is off, decorates all partitions exactly as the base does.
          #
          # @param previous [Object] previous partitions hash of the given topic (can be nil)
          # @param partitions [Hash] partition id => partition stats hash
          # @param change_d [Integer] time delta in ms
          def diff_partitions(previous, partitions, change_d)
            return super unless skip_unfetched_partitions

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
