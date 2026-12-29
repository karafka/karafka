# frozen_string_literal: true

module Karafka
  module Instrumentation
    module Callbacks
      # Consumer-group-specific librdkafka callbacks (rebalance events etc.)
      module ConsumerGroups
        # Callback that connects to the librdkafka rebalance callback and converts those events
        # into our internal events
        class Rebalance
          include Helpers::ConfigImporter.new(
            monitor: %i[monitor]
          )

          # @param subscription_group [Karafka::Routes::SubscriptionGroup] subscription group for
          #   which we want to manage rebalances
          # @param client_id [String] id of the client managing this rebalance
          # @param handlers [Array<Object>] internal handlers responding to both
          #   `on_rebalance_partitions_assigned` and `on_rebalance_partitions_revoked` (the
          #   rebalance manager and the buffer cleaner) that must run on every rebalance, whatever
          #   user subscribers do
          def initialize(subscription_group, client_id, handlers)
            @subscription_group = subscription_group
            @client_id = client_id
            @handlers = handlers
          end

          # Publishes an event that partitions are going to be revoked.
          # At this stage we can still commit offsets, etc.
          #
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          def on_partitions_revoke(tpl)
            instrument("partitions_revoke", tpl)
          end

          # Publishes an event that partitions are going to be assigned
          #
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          def on_partitions_assign(tpl)
            revoked = compute_missing_revoked
            on_partitions_revoked(revoked) unless revoked.empty?

            instrument("partitions_assign", tpl)
          end

          # Publishes an event that partitions were revoked. This is after we've lost them, so no
          # option to commit offsets.
          #
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          def on_partitions_revoked(tpl)
            instrument("partitions_revoked", tpl) do |event|
              @handlers.each { |handler| handler.on_rebalance_partitions_revoked(event) }
            end
          end

          # Publishes an event that partitions were assigned.
          #
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          def on_partitions_assigned(tpl)
            instrument("partitions_assigned", tpl) do |event|
              @handlers.each { |handler| handler.on_rebalance_partitions_assigned(event) }
            end
          end

          private

          # Computes everything this subscription group still holds when an eager assign arrives.
          #
          # librdkafka can assign an eager member's partitions again without revoking the previous
          # ones: a metadata change while the member waits for its assign call makes it rejoin
          # without a revoke (`rd_kafka_cgrp_revoke_all_rejoin`, rdkafka_cgrp.c). An eager assign
          # replaces the whole assignment, so unless we report these partitions as revoked, nothing
          # would know that the previous assignment is gone.
          #
          # @return [Rdkafka::Consumer::TopicPartitionList] partitions that librdkafka did not
          #   revoke. Empty after a regular revoke and for groups that are not eager.
          #
          # @note The tracker forgets the assignment when it detects that it was lost. After a loss
          #   between two such assigns we have nothing to compare with and the list is empty.
          def compute_missing_revoked
            tpl = ::Rdkafka::Consumer::TopicPartitionList.new

            return tpl unless @subscription_group.eager_rebalance?

            AssignmentsTracker.current.each do |topic, partitions|
              next unless topic.subscription_group.id == @subscription_group.id

              tpl.add_topic(topic.name, partitions)
            end

            tpl.freeze
          end

          # Publishes info that a rebalance event of a given type has happened.
          #
          # When a block is given, it runs first, before the event is published. The internal
          # rebalance handlers go there: the notifications bus stops at the first subscriber that
          # raises, so calling them here keeps Karafka's own handling independent of user
          # subscribers.
          #
          # @param name [String] name of the event
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          # @yieldparam event [Karafka::Core::Monitoring::Event] the rebalance event, before it is
          #   published
          def instrument(name, tpl)
            event_name = "rebalance.#{name}"

            payload = {
              caller: self,
              # We keep the id references here for backwards compatibility as some of the monitors
              # may use the id references
              subscription_group_id: @subscription_group.id,
              subscription_group: @subscription_group,
              # `consumer_group_id:` / `consumer_group:` are kept for backwards compatibility.
              # `group_id:` / `group:` are the forward-looking polymorphic keys and carry the same
              # value. The legacy keys will be retired once share groups land.
              consumer_group_id: @subscription_group.group.id,
              consumer_group: @subscription_group.group,
              group_id: @subscription_group.group.id,
              group: @subscription_group.group,
              client_id: @client_id,
              tpl: tpl
            }

            yield(Karafka::Core::Monitoring::Event.new(event_name, payload)) if block_given?

            monitor.instrument(event_name, payload)
          rescue => e
            monitor.instrument(
              "error.occurred",
              caller: self,
              subscription_group_id: @subscription_group.id,
              consumer_group_id: @subscription_group.group.id,
              group_id: @subscription_group.group.id,
              type: "callbacks.rebalance.#{name}.error",
              client_id: @client_id,
              error: e
            )
          end
        end
      end
    end
  end
end
