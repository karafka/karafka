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
    module ScheduledMessages
      # Consumer that coordinates scheduling of messages when the time comes
      class Consumer < Karafka::BaseConsumer
        include Helpers::ConfigImporter.new(
          dispatcher_class: %i[scheduled_messages dispatcher_class]
        )

        # In case there is an extremely high turnover of messages, EOF may never kick in,
        # effectively not changing status from loading to loaded. We use the time consumer instance
        # was created + a buffer time to detect such a case (loading + messages from the time it
        # was already running) to switch the state despite no EOF
        # This is in seconds
        GRACE_PERIOD = 15

        private_constant :GRACE_PERIOD

        # Prepares the initial state of all stateful components
        def initialized
          # Built once per assignment, not per day reload: it tracks targets confirmed delivered
          # whose tombstone is not confirmed yet, so a reload does not send them a second time
          @dispatcher = dispatcher_class.new(topic.name, partition)
          @daily_buffer = DailyBuffer.new
          @max_epoch = MaxEpoch.new
          clear!
          # A new assignment must load the day from the start of the topic like a reload does,
          # and `#reload!` only seeks to the earliest while the state is still fresh
          @state.fresh!
          @reloads = 0
        end

        # Processes messages and runs dispatch (via tick) if needed
        def consume
          return if reload!

          messages.each do |message|
            SchemaValidator.call(message)

            # We always track offsets of messages, even if they would be later on skipped or
            # ignored for any reason. That way we have debug info that is useful once in a while.
            @tracker.offsets(message)

            process_message(message)
          end

          @states_reporter.call

          # Clamp to the wall clock: a future-dated message timestamp (producer clock skew or an
          # explicitly set future timestamp) must not be treated as proof of catch-up. Otherwise a
          # single future-dated message read mid-backlog would flip `loaded!` while older tombstones
          # at higher offsets are still unread, dispatching schedules whose cancelling tombstones
          # have not been loaded yet (double dispatch). Mirrors the `[timestamp, now].min` clamp in
          # the batch metadata builder.
          recent_timestamp = [messages.last.timestamp.to_i, Time.now.to_i].min
          post_started_timestamp = @tracker.started_at + GRACE_PERIOD

          # If we started getting messages that are beyond the current time, it means we have
          # loaded enough to start scheduling. The upcoming messages are from the future looking
          # from perspective of the current consumer start. We add a bit of grace period not to
          # deal with edge cases
          loaded! if @state.loading? && recent_timestamp > post_started_timestamp

          eofed if eofed?

          # Unless given day data is fully loaded we should not dispatch any notifications nor
          # should we mark messages.
          return unless @state.loaded?

          tick

          # Despite the fact that we need to load the whole stream once a day we do mark.
          # We mark as consumed for two main reasons:
          #   - by marking we can indicate to Web UI and other monitoring tools that we have a
          #     potential real lag with loading schedules in case there would be a lot of messages
          #     added to the schedules topic
          #   - we prevent a situation where there is no notion of this consumer group in the
          #     reporting, allowing us to establish "presence"
          mark_as_consumed(messages.last)
        end

        # Runs end of file operations
        def eofed
          return if reload!

          # If end of the partition is reached, it always means all data is loaded
          loaded!
        end

        # Performs periodic operations when no new data is provided to the topic partition
        def tick
          return if reload!

          # We should not dispatch any data until the whole state is loaded. We need to make sure,
          # that all tombstone events are loaded not to duplicate dispatches
          return unless @state.loaded?

          # We first collect all the data for dispatch and then dispatch it in sync batches. A
          # key leaves the daily buffer only once its message and its tombstone are both
          # confirmed delivered, so a failure on either half keeps the schedule for the next
          # tick: at-least-once with a non-transactional producer (a target confirmed just
          # before the process stopped or the partition moved can be sent again) and
          # exactly-once with a transactional one. Delivery failures the dispatcher handled
          # internally are reported here, not raised, so one undeliverable schedule does not
          # stop the others from being dispatched. A failure WaterDrop raises before producing
          # (an invalid message, a middleware error) or a broker-wide delivery timeout still
          # stops the tick and is retried on the next one.
          @daily_buffer.for_dispatch do |message|
            @dispatcher << message
          end

          @dispatcher.flush do |dispatched_keys, errors|
            dispatched_keys.each { |key| @daily_buffer.delete(key) }

            errors.each do |error|
              Karafka.monitor.instrument(
                "error.occurred",
                error: error,
                caller: self,
                type: "consumer.tick.error"
              )
            end
          end

          @states_reporter.call
        end

        # Move the state to shutdown and publish immediately
        def shutdown
          @state.stopped!
          @states_reporter.call!
        end

        private

        # Takes each message and adds it to the daily accumulator if needed or performs other
        # accumulator and time related per-message operations.
        # @param message [Karafka::Messages::Message]
        def process_message(message)
          # If this is a schedule message we need to check if this is for today. Tombstone events
          # are always considered immediate as they indicate, that a message with a given key
          # was already dispatched or that user decided not to dispatch and cancelled the dispatch
          # via tombstone publishing.
          if message.headers["schedule_source_type"] == "schedule"
            time = message.headers["schedule_target_epoch"]

            # Do not track historical below today as those will be reflected in the daily buffer
            @tracker.future(message) if time >= @today.starts_at

            if time > @today.ends_at || time < @max_epoch.to_i
              # This key may already be loaded for today with an older schedule. Since it was moved
              # to a later day, remove the old one. Otherwise it would still be sent today and its
              # tombstone would also cancel the new one.
              #
              # We skip this when the epoch is too old (below max epoch): such a message is
              # ignored, so it must not cancel a valid schedule.
              if time > @today.ends_at
                metadata = message.metadata
                # Same value as `message.key`, but without caching it, as we discard this message
                # below
                @daily_buffer.delete(metadata.deserializers.key.call(metadata))
              end

              # Clean the message immediately when not needed (won't be scheduled) to preserve
              # memory
              message.clean!

              return
            end
          end

          # Tombstone events are only published after we have dispatched given message. This means
          # that we've got that far in the dispatching time. This allows us (with a certain buffer)
          # to quickly reject older messages (older in sense of being scheduled for previous times)
          # instead of loading them into memory until they are expired
          if message.headers["schedule_source_type"] == "tombstone"
            @max_epoch.update(message.headers["schedule_target_epoch"])
          end

          # Add to buffer all tombstones and messages for the same day
          @daily_buffer << message
        end

        # Moves the offset back and re-seeks and reloads the current day not dispatched assignments
        def reload!
          # If this is a new assignment we always need to seek from beginning to load the data
          if @state.fresh?
            clear!
            @reloads += 1
            seek(:earliest)

            return true
          end

          # Unless state is loaded we do not do anything more because we're in the loading process
          return false unless @state.loaded?

          # If day has ended we reload and start new day with new schedules
          if @today.ended?
            clear!
            @reloads += 1
            seek(:earliest)

            return true
          end

          false
        end

        # Moves the state to loaded and publishes the state update
        def loaded!
          @state.loaded!
          # Only schedules still held by the daily buffer can still be waiting for their
          # tombstone. Forget the confirmed targets of everything else, so the dispatcher
          # does not remember them without a bound on a long assignment.
          @dispatcher.evict(@daily_buffer)
          tags.add(:state, @state.to_s)
          @states_reporter.call!
        end

        # Resets all buffers and states so we can start a new day with a clean slate
        # The dispatcher is not reset: it keeps the targets confirmed delivered whose tombstone
        # is not confirmed yet, so a day reload does not send them a second time.
        def clear!
          # The max epoch lets the reload skip the schedules already dispatched instead of loading
          # all of them into memory. It starts over only when it would also skip a schedule that
          # still waits for its dispatch.
          oldest_epoch = @daily_buffer.oldest_epoch
          @max_epoch = MaxEpoch.new if oldest_epoch && oldest_epoch < @max_epoch.to_i

          @daily_buffer = DailyBuffer.new
          @today = Day.new
          @tracker = Tracker.new
          @state = State.new
          @state.loading!
          @states_reporter = Helpers::IntervalRunner.new do
            @tracker.today = @daily_buffer.size
            @tracker.state = @state.to_s
            @tracker.reloads = @reloads

            @dispatcher.state(@tracker)
          end

          tags.add(:state, @state.to_s)
        end
      end
    end
  end
end
