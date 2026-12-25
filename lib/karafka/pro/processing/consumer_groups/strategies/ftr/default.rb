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
    module Processing
      module ConsumerGroups
        module Strategies
          module Ftr
            # Only filtering enabled
            module Default
              include Strategies::Default

              # Just filtering enabled
              FEATURES = %i[
                filtering
              ].freeze

              # Empty run when running on idle means we need to filter
              def handle_idle
                monitor.instrument("consumer.idle", caller: self) do
                  next if topic.expiring.dispatch_to && !handle_idle_expired_dispatch

                  handle_post_filtering
                end
              ensure
                coordinator.decrement(:idle)
              end

              # Forwards expired messages before the user code runs, so nothing marks offsets past
              # them before they are acknowledged by the target topic
              def handle_before_user_consume
                dispatch_expired_messages if topic.expiring.dispatch_to
              end

              # Standard flow without any features
              def handle_after_consume
                coordinator.on_finished do |last_group_message|
                  return if revoked?

                  if coordinator.success?
                    coordinator.pause_tracker.reset

                    # Do not mark last message if pause happened. This prevents a scenario where
                    # pause is overridden upon rebalance by marking
                    return if coordinator.manual_pause?

                    mark_as_consumed(last_group_message)

                    handle_post_filtering
                  else
                    retry_after_pause
                  end
                end
              end

              # Forwards expired messages of a batch from which all messages were filtered out.
              #
              # @return [Boolean] true when the flow can continue, false when the dispatch failed
              #   and the partition was paused to retry it
              def handle_idle_expired_dispatch
                dispatched = dispatch_expired_messages

                # With manual offset management, the user owns the offsets
                if dispatched && !topic.manual_offset_management?
                  cursor = coordinator.filter.cursor

                  # Other filters (delaying, throttling) need messages from their cursor on again,
                  # so expired messages placed after it cannot move the offset
                  index = dispatched.rindex { |message| before_filtering_cursor?(message, cursor) }

                  mark_as_consumed(dispatched[index]) if index
                end

                true
              rescue Errors::ExpiredDispatchError => e
                monitor.instrument(
                  "error.occurred",
                  caller: self,
                  error: e,
                  type: "consumer.expired.dispatch.error"
                )

                first_pending = expiring_filter.pending.first
                cursor = coordinator.filter.cursor

                # Without seeking back, the next poll would return newer messages and marking them
                # would commit past the messages that were not forwarded or not processed yet
                retry_from = before_filtering_cursor?(first_pending, cursor) ? first_pending : cursor
                pause(retry_from.offset, nil, false)

                false
              end

              # @param message [Karafka::Messages::Message]
              # @param cursor [Karafka::Messages::Message, Karafka::Messages::Seek, nil] filters
              #   cursor. Its offset can be a time
              # @return [Boolean] is the message placed before the cursor
              def before_filtering_cursor?(message, cursor)
                return true unless cursor
                return message.timestamp < cursor.offset if cursor.offset.is_a?(Time)

                message.offset < cursor.offset
              end

              # Produces expired messages of the current batch to the expiring `dispatch_to` topic
              # and waits for the acknowledgements.
              #
              # @return [Array<Karafka::Messages::Message>, nil] forwarded messages or nil if there
              #   was nothing to forward
              # @raise [Karafka::Errors::ExpiredDispatchError] when the dispatch failed
              def dispatch_expired_messages
                return nil if revoked?

                expirer = expiring_filter
                pending = expirer.pending

                # Pending messages are cleared only after they are acknowledged, so empty means
                # there is nothing to wait for and most batches can skip the lock
                return nil if pending.empty?

                # Virtual partitions of one partition share the filter: the first one dispatches
                # and the others find nothing pending
                coordinator.expired_dispatch_mutex.synchronize do
                  return nil if pending.empty?

                  dispatch_to = topic.expiring.dispatch_to

                  pending.each do |message|
                    raise(Cleaner::Errors::MessageCleanedError) if message.cleaned?
                  end

                  forwarded = pending.map do |message|
                    forwarded_message = Forwarding.build_message(message, topic, dispatch_to)
                    forwarded_message[:headers][Forwarding::SOURCE_TIMESTAMP_HEADER] =
                      (message.timestamp.to_f * 1_000).round.to_s
                    forwarded_message
                  end

                  begin
                    producer.produce_many_sync(forwarded)
                  rescue
                    raise Errors::ExpiredDispatchError, dispatch_to
                  end

                  dispatched = pending.dup
                  expirer.forwarded!(dispatched)

                  monitor.instrument(
                    "filtering.expired.dispatched",
                    caller: self,
                    topic: topic.name,
                    partition: partition,
                    subscription_group: topic.subscription_group,
                    dispatch_to: dispatch_to,
                    count: dispatched.size,
                    first_offset: dispatched.first.offset,
                    last_offset: dispatched.last.offset,
                    messages: dispatched
                  )

                  dispatched
                end
              end

              # @return [Filters::Expirer] expiring filter of this topic partition
              def expiring_filter
                coordinator.filter.filters.find { |filter| filter.is_a?(Filters::Expirer) }
              end

              # Throttles by pausing for an expected time period if throttling is needed or seeks
              # in case the throttle expired. Throttling may expire because we throttle before
              # processing starts and we need to compensate for processing time. It may turn out
              # that we don't have to pause but we need to move the offset because we skipped some
              # messages due to throttling filtering.
              # @return [Boolean] was any form of throttling operations (pause or seek) needed
              def handle_post_filtering
                filter = coordinator.filter

                # We pick the timeout before the action because every action takes time. This time
                # may then mean we end up having throttle time equal to zero when pause is needed
                # and this should not happen
                throttle_timeout = filter.timeout

                # If user requested marking when applying filter, we mark. We may be in the user
                # flow but even then this is not a problem. Older offsets will be ignored since
                # we do not force the offset update (expected) and newer are on the user to control.
                # This can be primarily used when filtering large quantities of data to mark on the
                # idle runs, so lag reporting is aware that those messages were not consumed but also
                # are no longer relevant
                if filter.mark_as_consumed?
                  send(
                    filter.marking_method,
                    filter.marking_cursor
                  )
                end

                case filter.action
                when :skip
                  nil
                when :seek
                  # User direct actions take priority over automatic operations
                  # If we've already seeked we can just resume operations, nothing extra needed
                  return resume if coordinator.manual_seek?

                  throttle_message = filter.cursor

                  monitor.instrument(
                    "filtering.seek",
                    caller: self,
                    message: throttle_message
                  ) do
                    seek(throttle_message.offset, false)
                  end

                  resume
                when :pause
                  # User direct actions take priority over automatic operations
                  return nil if coordinator.manual_pause?

                  throttle_message = filter.cursor

                  monitor.instrument(
                    "filtering.throttled",
                    caller: self,
                    message: throttle_message,
                    timeout: throttle_timeout
                  ) do
                    pause(throttle_message.offset, throttle_timeout, false)
                  end
                else
                  raise Karafka::Errors::UnsupportedCaseError, filter.action
                end
              end
            end
          end
        end
      end
    end
  end
end
