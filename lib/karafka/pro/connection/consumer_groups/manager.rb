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
    module Connection
      # Consumer-group-specific Pro connection components (the multiplexing connection manager and
      # its lifecycle listener). Parallel `ShareGroups` will live next to this namespace once
      # KIP-932 lands.
      module ConsumerGroups
        # Manager that can handle working with multiplexed connections.
        #
        # This manager takes into consideration the number of partitions assigned to the topics and
        # does its best to balance. Additional connections may not always be utilized because
        # alongside of them, other processes may "hijack" the assignment. In such cases those extra
        # empty connections will be turned off after a while.
        #
        # @note Manager operations relate to consumer groups and not subscription groups. Since
        #   cluster operations can cause consumer group wide effects, we always apply only one
        #   change on a consumer group.
        class Manager < Karafka::Connection::Manager
          include Core::Helpers::Time

          # Creates new manager instance
          def initialize
            super
            @changes = Hash.new { |h, k| h[k] = fresh_change }

            # Ids of subscription groups that use the KIP-848 consumer group protocol
            @consumer_protocol_ids = Set.new
          end

          # Registers listeners and starts the scaling procedures
          #
          # When using dynamic multiplexing, it will start the absolute minimum of connections for
          # subscription group available.
          #
          # @param listeners [Connection::ListenersBatch]
          def register(listeners)
            @listeners = listeners

            # Preload all the keys into the hash so we never add keys to changes but just change them
            listeners.each do |listener|
              subscription_group = listener.subscription_group

              @changes[subscription_group.id]

              next unless consumer_protocol?(subscription_group)

              @consumer_protocol_ids << subscription_group.id
            end

            in_sg_families do |first_subscription_group, sg_listeners|
              multiplexing = first_subscription_group.multiplexing

              if multiplexing.active? && multiplexing.dynamic?
                # Start as many boot listeners as user wants. If not configured, starts half of max.
                sg_listeners.first(multiplexing.boot).each(&:start!)
              else
                sg_listeners.each(&:start!)
              end
            end
          end

          # Collects data from the statistics about given subscription group. This is used to ensure
          # that we do not rescale short after rebalances, deployments, etc.
          # @param subscription_group_id [String] id of the subscription group for which statistics
          #   were emitted
          # @param statistics [Hash] emitted statistics
          #
          # @note Please note that while we collect here per subscription group, we use those
          #   metrics collectively on a whole consumer group. This reduces the friction.
          def notice(subscription_group_id, statistics)
            cgrp = statistics["cgrp"]
            change = @changes[subscription_group_id]
            join_state = cgrp["join_state"]

            # Track for how long the listener has been in its current join state
            unless change[:join_state] == join_state
              change[:join_state_changed_at] = monotonic_now
            end

            unassigned = unassigned?(subscription_group_id, cgrp)

            times = []
            # Broker stateage is in microseconds, so we convert it to milliseconds. The cgrp
            # stateage and rebalance_age are already in milliseconds
            # We monitor broker changes to make sure we do not introduce extra friction
            times << (statistics["brokers"].values.map { |stats| stats["stateage"] }.min / 1_000)
            times << cgrp["stateage"]

            # A member that was never assigned anything reports rebalance age of 0 forever, so
            # instead we use the time it has spent waiting without an assignment
            times << if unassigned
              monotonic_now - change[:join_state_changed_at]
            else
              cgrp["rebalance_age"]
            end

            change.merge!(
              state_age: times.min,
              join_state: join_state,
              unassigned: unassigned,
              state: cgrp["state"]
            )
          end

          # Shuts down all the listeners when it is time (including moving to quiet) or rescales
          # when it is needed
          def control
            Karafka::App.done? ? shutdown : rescale
          end

          private

          # Handles the shutdown and quiet flows
          def shutdown
            active_listeners = @listeners.active

            # When we are done processing immediately quiet all the listeners so they do not pick up
            # new work to do
            once(:quiet!) { active_listeners.each(&:quiet!) }

            # If we are in the process of moving to quiet state, we need to check it.
            if Karafka::App.quieting?
              # If we are quieting but not all active listeners are quiet we need to wait for all of
              # them to reach the quiet state
              return unless active_listeners.all?(&:quiet?)

              once(:quieted!) { Karafka::App.quieted! }
            end

            # Do nothing if we moved to quiet state and want to be in it
            return if Karafka::App.quiet?

            # Since separate subscription groups are subscribed to different topics, there is no risk
            # in shutting them down independently even if they operate in the same subscription group
            in_sg_families do |first_subscription_group, sg_listeners|
              active_sg_listeners = sg_listeners.select(&:active?)

              # Do nothing until all listeners from the same consumer group are quiet. Otherwise we
              # could have problems with in-flight rebalances during shutdown
              next unless active_sg_listeners.all?(&:quiet?)

              # Do not stop the same family twice
              once(:stop!, family_key(first_subscription_group)) do
                active_sg_listeners.each(&:stop!)
              end
            end

            return unless @listeners.active.all?(&:stopped?)

            # All listeners including pending need to be moved at the end to stopped state for
            # the whole server to stop
            once(:stop!) { @listeners.each(&:stopped!) }
          end

          # Handles two scenarios:
          #   - Selects subscriptions that could benefit from having more parallel connections
          #     to kafka and then upscales them
          #   - Selects subscriptions that are idle (have nothing subscribed to them) and then shuts
          #     them down
          #
          # We always run scaling down and up because it may be applicable to different CGs
          def rescale
            scale_down
            scale_up
          end

          # Checks for connections without any assignments and scales them down.
          # Does that only for dynamically multiplexed subscription groups
          def scale_down
            sgs_in_use = Karafka::App.assignments.keys.map(&:subscription_group).uniq

            # Select connections for scaling down
            in_sg_families do |first_subscription_group, sg_listeners|
              next unless stable?(sg_listeners)

              multiplexing = first_subscription_group.multiplexing

              next unless multiplexing.active?
              next unless multiplexing.dynamic?

              # If we cannot downscale, do not
              next if sg_listeners.count(&:active?) <= multiplexing.min

              sg_listeners.each do |sg_listener|
                # Do not stop connections with subscriptions
                next if sgs_in_use.include?(sg_listener.subscription_group)
                # Skip listeners that are already in standby
                next unless sg_listener.active?

                touch(sg_listener.subscription_group.id)

                # Shut down not used connection
                sg_listener.stop!

                break
              end
            end
          end

          # Checks if we have space to scale and if there are any assignments with multiple topics
          # partitions assigned in sgs that can be scaled. If that is the case, we scale up.
          def scale_up
            multi_part_sgs_families = Karafka::App
              .assignments
              .select { |_, partitions| partitions.size > 1 }
              .keys
              .map { |topic| family_key(topic.subscription_group) }
              .uniq

            # Select connections for scaling up
            in_sg_families do |first_subscription_group, sg_listeners|
              next unless stable?(sg_listeners)

              multiplexing = first_subscription_group.multiplexing

              next unless multiplexing.active?
              next unless multiplexing.dynamic?
              # If we cannot upscale, do not
              next if sg_listeners.count(&:active?) >= multiplexing.max

              sg_listeners.each do |sg_listener|
                next unless multi_part_sgs_families.include?(family_key(sg_listener.subscription_group))
                # Skip already active connections
                next unless sg_listener.pending? || sg_listener.stopped?
                # Ensure that the listener thread under which we operate is already stopped and
                # is not dangling. While not likely to happen, this may protect against a
                # case where a shutdown critical crash would case a restart of the same listener
                next if sg_listener.alive?

                touch(sg_listener.subscription_group.id)
                sg_listener.start!

                break
              end
            end
          end

          # Indicates, that something has changed on a subscription group. We consider every single
          # change we make as a change to the setup as well.
          #
          # Statistics collected so far come from the previous consumer instance of this
          # subscription group, so we forget them. Otherwise a restarted listener would be judged on
          # a stable state its new consumer did not reach yet.
          #
          # @param subscription_group_id [String]
          def touch(subscription_group_id)
            @changes[subscription_group_id].merge!(fresh_change)
          end

          # @return [Hash] change details of a subscription group with no statistics yet
          def fresh_change
            {
              state: "",
              join_state: "",
              join_state_changed_at: monotonic_now,
              unassigned: false,
              state_age: 0,
              changed_at: monotonic_now
            }
          end

          # @param sg_listeners [Array<Listener>] listeners from one multiplexed sg
          # @return [Boolean] is given subscription group listeners set stable. It is considered
          #   stable when it had no changes happening on it recently and all relevant states in it
          #   are also stable. This is a strong indicator that no rebalances or other operations are
          #   happening at a given moment.
          def stable?(sg_listeners)
            # Must stay a local, not a memoized `@scale_delay`: this manager is a single process-wide
            # instance shared by every subscription-group family, so memoizing here would freeze the
            # first family's `scale_delay` and apply it to all the others, making them ignore their
            # own configured value.
            scale_delay = sg_listeners.first.subscription_group.multiplexing.scale_delay

            sg_listeners.all? do |sg_listener|
              # If a listener is not active, we do not take it into consideration when looking at
              # the stability data
              next true unless sg_listener.active?

              state = @changes[sg_listener.subscription_group.id]

              state[:state_age] >= scale_delay &&
                (monotonic_now - state[:changed_at]) >= scale_delay &&
                state[:state] == "up" &&
                (state[:join_state] == "steady" || state[:unassigned])
            end
          end

          # @param subscription_group [Karafka::Routing::SubscriptionGroup]
          # @return [Boolean] does this subscription group use the KIP-848 consumer group protocol
          def consumer_protocol?(subscription_group)
            subscription_group.kafka[:"group.protocol"].to_s.casecmp?("consumer")
          end

          # With the KIP-848 consumer group protocol, a healthy member that the broker never
          # assigned any partitions to stays in the "init" join state and never reaches "steady".
          # This happens when there are more members than partitions. Such a member is not in the
          # middle of any rebalance, so it should not block scaling of its subscription group.
          #
          # @param subscription_group_id [String]
          # @param cgrp [Hash] consumer group statistics
          # @return [Boolean] is this a healthy, consumer protocol member without any assignment
          def unassigned?(subscription_group_id, cgrp)
            @consumer_protocol_ids.include?(subscription_group_id) &&
              cgrp["state"] == "up" &&
              cgrp["join_state"] == "init" &&
              cgrp["assignment_size"].to_i.zero?
          end

          # Yields listeners in groups based on their subscription groups
          # @yieldparam [Karafka::Routing::SubscriptionGroup] first subscription group out of the
          #   family
          # @yieldparam [Array<Listener>] listeners of a single subscription group
          def in_sg_families
            grouped = @listeners.group_by { |listener| family_key(listener.subscription_group) }

            grouped.each_value do |listeners|
              listener = listeners.first

              yield(
                listener.subscription_group,
                listeners
              )
            end
          end

          # @param subscription_group [Karafka::Routing::SubscriptionGroup]
          # @return [Array<String>] key of the multiplexed family. Subscription group names are
          #   unique only within a consumer group, so the name alone is not enough
          def family_key(subscription_group)
            [subscription_group.consumer_group.id, subscription_group.name]
          end
        end
      end
    end
  end
end
