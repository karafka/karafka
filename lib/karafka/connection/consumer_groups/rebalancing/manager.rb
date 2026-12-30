# frozen_string_literal: true

module Karafka
  module Connection
    # Consumer-group-specific connection components (the client, listener, pauses manager,
    # connection mode and rebalance handling driven by the consumer group protocol). Parallel
    # `ShareGroups` will live next to this namespace once KIP-932 lands.
    module ConsumerGroups
      # Components that react to consumer group rebalances: tracking of the assignment changes and
      # keeping the already polled data consistent with them
      module Rebalancing
        # Manager for tracking changes in the partitions assignment after the assignment is done.
        #
        # We need tracking of those to clean up consumers that will no longer process given
        # partitions as they were taken away.
        #
        # @note It only tracks the state. Removing messages impacted by a rebalance from the buffer
        #   is the responsibility of the `BufferCleaner`
        #
        # @note It does not subscribe itself to the instrumentation pipeline. The rebalance callback
        #   of the client that creates it calls it directly, before the rebalance events reach user
        #   subscribers
        #
        # @note Since this does not happen really often, we try to stick with same objects for the
        #   empty states most of the time, so we don't create many objects during the manager life
        #
        # @note Internally in the rebalance manager we have a notion of lost partitions. Partitions
        #   that are lost, are those that got revoked but did not get re-assigned back. We do not
        #   expose this concept outside and we normalize to have them revoked, as it is irrelevant
        #   from the rest of the code perspective as only those that are lost are truly revoked.
        #
        # @note For cooperative-sticky `#assigned_partitions` holds only the recently assigned
        #   partitions, not all the partitions that are owned
        #
        # @note We have to have the `subscription_group_id` reference because each rebalance event
        #   payload carries the subscription group it belongs to and we track changes only for the
        #   subscription group of the client that created this manager
        class Manager
          # Empty array for internal usage not to create new objects
          EMPTY_ARRAY = [].freeze

          attr_reader :assigned_partitions, :revoked_partitions

          # @return [Hash{String => Array<Integer>}] partitions revoked and then assigned back since
          #   the last `#clear`. Other than `#assigned_partitions`, which holds only the last event,
          #   it covers all of them, because several rebalances can be served before we get to react
          attr_reader :reassigned_partitions

          private_constant :EMPTY_ARRAY

          # @param subscription_group_id [String] subscription group id
          # @return [Manager]
          def initialize(subscription_group_id)
            @assigned_partitions = {}
            @revoked_partitions = {}
            @reassigned_partitions = {}
            @changed = false
            @active = false
            @subscription_group_id = subscription_group_id
          end

          # Resets the rebalance manager state
          # This needs to be done before each polling loop as during the polling, the state may be
          # changed
          def clear
            @assigned_partitions.clear
            @revoked_partitions.clear
            @reassigned_partitions.clear
            @changed = false
          end

          # @return [Boolean] indicates a state change in the partitions assignment
          def changed?
            @changed
          end

          # @return [Boolean] true if there was at least one rebalance
          # @note This method is needed to make sure that when using cooperative-sticky, we do not
          #   close until first rebalance. Otherwise librdkafka may crash.
          # @see https://github.com/confluentinc/librdkafka/issues/4312
          def active?
            @active
          end

          # Callback that kicks in inside of rdkafka, when new partitions were assigned.
          #
          # @private
          # @param event [Karafka::Core::Monitoring::Event]
          def on_rebalance_partitions_assigned(event)
            # Apply changes only for our subscription group
            return unless event[:subscription_group_id] == @subscription_group_id

            @active = true
            @assigned_partitions = event[:tpl].to_h.transform_values { |part| part.map(&:partition) }
            @changed = true

            @assigned_partitions.each do |topic, partitions|
              back = partitions & @revoked_partitions.fetch(topic, EMPTY_ARRAY)

              next if back.empty?

              @reassigned_partitions[topic] = @reassigned_partitions.fetch(topic, EMPTY_ARRAY) | back
            end
          end

          # Callback that kicks in inside of rdkafka, when partitions were revoked.
          #
          # @private
          # @param event [Karafka::Core::Monitoring::Event]
          def on_rebalance_partitions_revoked(event)
            # Apply changes only for our subscription group
            return unless event[:subscription_group_id] == @subscription_group_id

            @active = true
            revoked = event[:tpl].to_h.transform_values { |part| part.map(&:partition) }
            # One poll can serve several rebalance events, so a revoke must not drop an earlier one
            @revoked_partitions = @revoked_partitions.merge(revoked) { |_, before, now| before | now }
            @changed = true

            revoked.each do |topic, partitions|
              # Taken away again, so no longer assigned back
              next unless @reassigned_partitions.key?(topic)

              @reassigned_partitions[topic] -= partitions
            end
          end
        end
      end
    end
  end
end
