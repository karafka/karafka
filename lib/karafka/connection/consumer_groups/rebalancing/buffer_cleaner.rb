# frozen_string_literal: true

module Karafka
  module Connection
    module ConsumerGroups
      module Rebalancing
        # Removes from the raw messages buffer messages that a rebalance made obsolete, so a batch
        # interrupted by a rebalance never contains messages we should not process.
        #
        # @note The cleaning has to happen inside of the rebalance callbacks. They run before the
        #   poll that triggered them returns, so a message returned by this poll already belongs to
        #   the new assignment. Cleaning after the poll could remove it and it would not be fetched
        #   again.
        #
        # @note It does not subscribe itself to the instrumentation pipeline. The client that
        #   creates it does that
        #
        # @note We have to have the subscription group id because we have a global pipeline for
        #   notifications and we need to clean only upon rebalances of our subscription group
        class BufferCleaner
          # @param subscription_group [Karafka::Routing::SubscriptionGroup] subscription group
          # @param buffer [Karafka::Connection::RawMessagesBuffer]
          # @param manager [Karafka::Connection::ConsumerGroups::Rebalancing::Manager] the rebalance
          #   manager of the same subscription group
          # @return [BufferCleaner]
          def initialize(subscription_group, buffer, manager)
            @subscription_group_id = subscription_group.id
            @eager = subscription_group.eager_rebalance?
            @buffer = buffer
            @manager = manager
          end

          # Removes the buffered messages of the assigned partitions and of the partitions the
          # assign took away without a revoke.
          #
          # librdkafka can assign an eager member's partitions again without revoking them first:
          # a metadata change while the member waits for its assign call makes it rejoin without a
          # revoke (`rd_kafka_cgrp_revoke_all_rejoin`, rdkafka_cgrp.c). The new assignment restarts
          # each partition fetch from its committed offset (`rd_kafka_cgrp_assign`, rdkafka_cgrp.c),
          # so what was taken under the previous assignment would be handed over again, going back
          # in offsets.
          #
          # The same assign can also take partitions away with no revoke of their own. The manager
          # reports those in its revoked partitions, so their messages have to go as well.
          #
          # Incremental assigns (cooperative-sticky, KIP-848) never list partitions the member
          # already owns (`rd_kafka_cgrp_handle_assignment_cooperative`, rdkafka_cgrp.c), so there
          # is nothing to remove there and the ignored `__CONFLICT` return of
          # `rd_kafka_incremental_assign` in `on_cooperative_rebalance`
          # (patches/rdkafka/bindings.rb) could make us drop messages that are not fetched again.
          #
          # @private
          # @param event [Karafka::Core::Monitoring::Event]
          def on_rebalance_partitions_assigned(event)
            return unless @eager
            # Apply changes only for our subscription group
            return unless event[:subscription_group_id] == @subscription_group_id

            # The client subscribes the manager before us, so it has already reported here the
            # partitions this assign took away without a revoke
            removed = event[:tpl].to_h.transform_values { |part| part.map(&:partition) }
            removed = removed.merge(@manager.revoked_partitions) { |_, ours, lost| ours | lost }

            remove(removed)
          end

          # We may have a case where in the middle of data polling, we've lost a partition.
          # In a case like this we should remove all the pre-buffered messages from lost partitions
          # as we are no longer responsible in a given process for processing those messages and
          # they should have been picked up by a different process.
          #
          # @private
          # @param event [Karafka::Core::Monitoring::Event]
          def on_rebalance_partitions_revoked(event)
            # Apply changes only for our subscription group
            return unless event[:subscription_group_id] == @subscription_group_id

            remove(event[:tpl].to_h.transform_values { |part| part.map(&:partition) })

            @buffer.uniq!
          end

          private

          # @param partitions [Hash{String => Array<Integer>}] partitions of which messages we want
          #   to remove from the buffer
          def remove(partitions)
            partitions.each do |topic, partitions|
              partitions.each do |partition|
                @buffer.delete(topic, partition)
              end
            end
          end
        end
      end
    end
  end
end
