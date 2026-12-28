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
        # @note It does not subscribe itself to the instrumentation pipeline. The client that
        #   creates it does that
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
        # @note We have to have the `subscription_group` reference because we have a global pipeline
        #   for notifications and we need to make sure we track changes only for things that are of
        #   relevance to our subscription group
        #
        # @note For eager groups we also keep the partitions owned under the last assignment, so an
        #   assign that takes partitions away without a revoke first can report them as revoked
        class Manager
          # Empty array for internal usage not to create new objects
          EMPTY_ARRAY = [].freeze

          attr_reader :assigned_partitions, :revoked_partitions

          private_constant :EMPTY_ARRAY

          # @param subscription_group [Karafka::Routing::SubscriptionGroup] subscription group
          # @return [Manager]
          def initialize(subscription_group)
            @assigned_partitions = {}
            @revoked_partitions = {}
            @owned_partitions = {}
            @changed = false
            @active = false
            @subscription_group_id = subscription_group.id
            @eager = subscription_group.eager_rebalance?
          end

          # Resets the rebalance manager state
          # This needs to be done before each polling loop as during the polling, the state may be
          # changed
          #
          # @note The owned partitions are not cleared here. The assignment that took them away
          #   without a revoke may arrive in a later polling loop than the one that owned them.
          def clear
            @assigned_partitions.clear
            @revoked_partitions.clear
            @changed = false
          end

          # Removes the information on the partitions owned under the last eager assignment
          #
          # @private
          #
          # @note The client calls this on reset, when librdkafka drops the assignment without a
          #   revoke callback. Without it, a stale owned set would report false revocations after
          #   the reconnection.
          def clear_owned_partitions
            @owned_partitions.clear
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

            return unless @eager

            # An eager assign replaces the whole assignment. librdkafka can serve one with no
            # revoke before it (`rd_kafka_cgrp_revoke_all_rejoin`, rdkafka_cgrp.c), clearing the
            # old assignment with no rebalance callback (`rd_kafka_cgrp_assign`, rdkafka_cgrp.c).
            # We report the owned partitions it took away as revoked, so their revoked jobs run
            # as after a regular revocation.
            lost = subtract(@owned_partitions, @assigned_partitions)
            @revoked_partitions = @revoked_partitions.merge(lost) { |_, before, now| before | now }
            # A dup, because #clear empties @assigned_partitions in place
            @owned_partitions = @assigned_partitions.transform_values(&:dup)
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

            # One poll can serve several rebalance events before the next #clear. On eager groups
            # we merge them, so a revoke does not drop a revocation an earlier assign in the same
            # poll reported for partitions it took away.
            if @eager
              @revoked_partitions = @revoked_partitions.merge(revoked) { |_, before, now| before | now }
              @owned_partitions = subtract(@owned_partitions, revoked)
            else
              @revoked_partitions = revoked
            end

            @changed = true
          end

          private

          # @param from [Hash{String => Array<Integer>}] partitions to subtract from
          # @param other [Hash{String => Array<Integer>}] partitions to subtract
          # @return [Hash{String => Array<Integer>}] what is left, without topics left empty
          def subtract(from, other)
            result = {}

            from.each do |topic, partitions|
              left = partitions - other.fetch(topic, EMPTY_ARRAY)
              result[topic] = left unless left.empty?
            end

            result
          end
        end
      end
    end
  end
end
