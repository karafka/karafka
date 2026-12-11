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
          # (owned by another group member) and `stopped` (revoked). A paused partition keeps
          # `active`, so pausing never removes its decoration.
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
              next if partition.is_a?(Hash) && SKIP_FETCH_STATES.key?(partition["fetch_state"])

              diff_all(filled_previous[pid], partition, change_d)
            end
          end
        end
      end
    end
  end
end
