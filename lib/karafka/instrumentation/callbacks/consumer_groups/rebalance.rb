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
            monitor: %i[monitor],
            logger: %i[logger]
          )

          # @param subscription_group [Karafka::Routes::SubscriptionGroup] subscription group for
          #   which we want to manage rebalances
          # @param client_id [String] id of the client managing this rebalance
          # @param handlers [Array<Object>] internal handlers that must run on every rebalance,
          #   whatever user subscribers do. Same as a monitor listener, each one responds to the
          #   `on_rebalance_*` methods of the events it needs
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
            instrument("partitions_revoked", tpl)
          end

          # Publishes an event that partitions were assigned.
          #
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
          def on_partitions_assigned(tpl)
            instrument("partitions_assigned", tpl)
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
          # The internal handlers run first, before the event is published. The notifications bus
          # stops at the first subscriber that raises, so calling the handlers here keeps
          # Karafka's own handling independent of user subscribers. For the same reason, a handler
          # that raises does not stop the others.
          #
          # @param name [String] name of the event
          # @param tpl [Rdkafka::Consumer::TopicPartitionList]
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

            event = Karafka::Core::Monitoring::Event.new(event_name, payload)
            handler_method = :"on_rebalance_#{name}"

            @handlers.each do |handler|
              handler.public_send(handler_method, event) if handler.respond_to?(handler_method)
            rescue => e
              instrument_error(name, e)
            end

            monitor.instrument(event_name, payload)
          rescue => e
            instrument_error(name, e)
          end

          # Publishes an error of a rebalance callback. It never raises: librdkafka runs the
          # callbacks from its native poll, and an error that leaves a pre-event callback skips
          # the offsets commit and the (un)assignment that follow it.
          #
          # @param name [String] name of the rebalance event
          # @param error [StandardError] error to publish
          def instrument_error(name, error)
            type = "callbacks.rebalance.#{name}.error"

            monitor.instrument(
              "error.occurred",
              caller: self,
              subscription_group_id: @subscription_group.id,
              consumer_group_id: @subscription_group.group.id,
              group_id: @subscription_group.group.id,
              type: type,
              client_id: @client_id,
              error: error
            )
          rescue => e
            # A failing logger has nothing left to report to, so its error stays here
            begin
              logger.error(
                "Could not publish the #{type} error (#{e.class}: #{e.message}); " \
                "the original error was (#{error.class}: #{error.message})"
              )
            rescue
              nil
            end
          end
        end
      end
    end
  end
end
