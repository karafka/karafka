# frozen_string_literal: true

module Karafka
  module Processing
    module ConsumerGroups
      # Coordinators builder used to build coordinators per topic partition
      #
      # It provides direct pauses access for revocation
      #
      # @note This buffer operates only from the listener loop, thus we do not have to make it
      #   thread-safe.
      class CoordinatorsBuffer
        include Helpers::ConfigImporter.new(
          coordinator_class: %i[internal processing consumer_groups coordinator_class]
        )

        # @param topics [Karafka::Routing::Topics]
        def initialize(topics)
          @pauses_manager = Connection::ConsumerGroups::PausesManager.new
          @coordinators = Hash.new { |h, k| h[k] = {} }
          @topics = topics
        end

        # @param topic_name [String] topic name
        # @param partition [Integer] partition number
        # @return [Karafka::Processing::ConsumerGroups::Coordinator] found or created coordinator
        def find_or_create(topic_name, partition)
          @coordinators[topic_name][partition] ||= begin
            routing_topic = @topics.find(topic_name)

            coordinator_class.new(
              routing_topic,
              partition,
              @pauses_manager.fetch(routing_topic, partition)
            )
          end
        end

        # Resumes processing of partitions for which pause time has ended.
        # @yieldparam [String] topic name
        # @yieldparam [Integer] partition number
        def resume(&)
          @pauses_manager.resume(&)
        end

        # @param topic_name [String] topic name
        # @param partition [Integer] partition number
        def revoke(topic_name, partition)
          partitions = @coordinators[topic_name] if @coordinators.key?(topic_name)

          return unless partitions
          return unless partitions.key?(partition)

          # Reset (or, if not currently paused, remove) the partition's pause tracker. This
          # prevents a stale retry attempt count from being reused as-is if we reclaim this
          # partition (which, with DLQ, would send the next failure straight to the dead letter
          # queue, skipping the retries) while also keeping `PausesManager#@pauses` from growing
          # unbounded. See `PausesManager#revoke` for the full reasoning
          @pauses_manager.revoke(@topics.find(topic_name), partition)

          # The fact that we delete here does not change the fact that the executor still holds the
          # reference to this coordinator. We delete it here, as we will no longer process any
          # new stuff with it and we may need a new coordinator if we regain this partition, but the
          # coordinator may still be in use
          partitions.delete(partition).revoke

          # Drop the topic entry entirely once it no longer tracks any partitions, so that
          # `@coordinators` does not grow unbounded across rebalances for topics whose names are
          # never reused (e.g. regex pattern subscriptions with ephemeral, per-discovery topic
          # names). Mirrors `PausesManager#delete`
          @coordinators.delete(topic_name) if partitions.empty?
        end

        # Clears coordinators and re-created the pauses manager
        # This should be used only for critical errors recovery
        def reset
          @pauses_manager.hold
          @pauses_manager = Connection::ConsumerGroups::PausesManager.new
          @coordinators.clear
        end
      end
    end
  end
end
