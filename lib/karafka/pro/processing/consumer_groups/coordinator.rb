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
        # Pro coordinator that provides extra orchestration methods useful for parallel processing
        # within the same partition
        class Coordinator < Karafka::Processing::ConsumerGroups::Coordinator
          extend Forwardable
          include Helpers::ConfigImporter.new(
            errors_tracker_class: %i[internal processing consumer_groups errors_tracker_class]
          )

          def_delegators :@collapser, :collapsed?, :collapse_until!

          attr_reader :filter, :virtual_offset_manager, :shared_mutex, :errors_tracker

          # @param args [Object] anything the base coordinator accepts
          def initialize(*args)
            super

            @executed = []
            @repeated_eof = false
            @eofed_paused_at = nil
            @seek_applied = false
            @errors_tracker = errors_tracker_class.new(topic, partition)
            @flow_mutex = Mutex.new
            # Lock for user code synchronization
            # We do not want to mix coordinator lock with the user lock not to create cases where
            # user imposed lock would lock the internal operations of Karafka
            # This shared lock can be used by the end user as it is not used internally by the
            # framework and can be used for user-facing locking
            @shared_mutex = Mutex.new
            @collapser = Collapser.new
            @filter = Coordinators::FiltersApplier.new(self)

            return unless topic.virtual_partitions?

            @virtual_offset_manager = Coordinators::VirtualOffsetManager.new(
              topic.name,
              partition,
              topic.virtual_partitions.offset_metadata_strategy
            )

            # We register our own "internal" filter to support filtering of messages that were marked
            # as consumed virtually
            @filter.filters << Filters::VirtualLimiter.new(
              @virtual_offset_manager,
              @collapser
            )
          end

          # Starts the coordination process
          # @param messages [Array<Karafka::Messages::Message>] messages for which processing we are
          #   going to coordinate.
          def start(messages)
            super

            @repeated_eof = false

            @collapser.refresh!(messages.first.offset)

            @filter.apply!(messages)

            # Do not clear coordinator errors storage when we are retrying, so we can reference the
            # errors that have happened during recovery. This can be useful for implementing custom
            # flows. There can be more errors than one when running with virtual partitions so we
            # need to make sure we collect them all. Under collapse when we reference a given
            # consumer we should be able to get all the errors and not just first/last.
            #
            # We use zero as the attempt mark because we are not "yet" in the attempt 1
            @errors_tracker.clear if attempt.zero?
            @executed.clear

            # We keep the old processed offsets until the collapsing is done and regular processing
            # with virtualization is restored
            @virtual_offset_manager.clear if topic.virtual_partitions? && !collapsed?

            @last_message = messages.last
          end

          # Starts the coordination of `#eofed` on a partition that was just paused for it
          def start_eofed
            @eofed_paused_at = pause_tracker.started_at
            @seek_applied = false
            # A manual pause from before would be taken for an active one because of our pause
            @manual_pause = false
          end

          # @return [Boolean] is the active pause the one made for `#eofed`
          # @note Runs on each `#resume`, so it does not use `#paused?`, which locks. There is no
          #   start time without an active pause
          def eofed_pause?
            !@eofed_paused_at.nil? && pause_tracker.started_at == @eofed_paused_at
          end

          # Releases one eofed job and after the last one ends the pause that was made for them
          #
          # @note Any other pause stays. User can pause in `#eofed` and when this pause ends before
          #   `#eofed` does, `#consume` can start next to it and pause as well
          # @note Needs to run also when `#eofed` did not, as otherwise the pause would never end
          def finish_eofed
            return unless decrement(:eofed).zero?
            # The listener may still be in its last poll. Resuming now would let it fetch new data
            # and start `#consume` after the stop or quiet request
            return if Karafka::App.done?

            pause_tracker.resume_started_at(@eofed_paused_at) do
              # librdkafka reports the eof again after each resume, also without any new data.
              # Running `#eofed` for it would pause and resume again and this would never end.
              @repeated_eof = !@seek_applied

              yield
            end
          end

          # Marks, that a seek moved the position, so the next eof will not be a repeated one
          def seek_applied
            @seek_applied = true
          end

          # @return [Boolean] true if the eof that was just received only repeats the previous one
          # @note It is true only once, as any later eof is a new one
          def skip_eof!
            return false unless @repeated_eof

            @repeated_eof = false

            true
          end

          # Sets the consumer failure status and additionally starts the collapse until
          #
          # @param consumer [Karafka::BaseConsumer] consumer that failed
          # @param error [StandardError] error from the failure
          # @note Errors tracker is updated under the coordinator lock because with virtual
          #   partitions many workers can fail at the same time and the tracker is not thread-safe
          def failure!(consumer, error)
            synchronize do
              super
              @errors_tracker << error
            end

            collapse_until!(@last_message.offset + 1)
          end

          # @return [Boolean] did any of the filters apply any logic that would cause use to run
          #   the filtering flow
          def filtered?
            @filter.applied?
          end

          # @return [Boolean] is the coordinated work finished or not
          # @note Used only in the consume operation context
          def finished?
            @running_jobs[:consume].zero?
          end

          # Runs synchronized code once for a collective of virtual partitions prior to work being
          # enqueued
          def on_enqueued
            @flow_mutex.synchronize do
              return unless executable?(:on_enqueued)

              yield(@last_message)
            end
          end

          # Runs given code only once per all the coordinated jobs upon starting first of them
          def on_started
            @flow_mutex.synchronize do
              return unless executable?(:on_started)

              yield(@last_message)
            end
          end

          # Runs given code once when all the work that is suppose to be coordinated is finished
          # It runs once per all the coordinated jobs and should be used to run any type of post
          # jobs coordination processing execution
          def on_finished
            @flow_mutex.synchronize do
              return unless finished?
              return unless executable?(:on_finished)

              yield(@last_message)
            end
          end

          # Runs once after a partition is revoked
          def on_revoked
            @flow_mutex.synchronize do
              return unless executable?(:on_revoked)

              yield(@last_message)
            end
          end

          # @param interval [Integer] milliseconds of activity
          # @return [Boolean] was this partition in activity within last `interval` milliseconds
          # @note Will return true also if currently active
          def active_within?(interval)
            # its always active if there's any job related to this coordinator that is still
            # enqueued or running
            return true if @running_jobs.values.any?(&:positive?)

            # Otherwise we check last time any job of this coordinator was active
            @changed_at + interval > monotonic_now
          end

          private

          # Checks if given action is executable once. If it is and true is returned, this method
          # will return false next time it is used.
          #
          # @param action [Symbol] what action we want to perform
          # @return [Boolean] true if we can
          # @note This method needs to run behind a mutex.
          def executable?(action)
            return false if @executed.include?(action)

            @executed << action

            true
          end
        end
      end
    end
  end
end
