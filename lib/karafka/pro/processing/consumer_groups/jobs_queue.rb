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
        # Enhanced processing queue that provides ability to build complex work-distribution
        # schedulers dedicated to particular job types
        #
        # Aside from the OSS queue capabilities it allows for jobless locking for advanced
        # schedulers
        class JobsQueue < Karafka::Processing::ConsumerGroups::JobsQueue
          include Core::Helpers::Time

          attr_accessor :in_processing

          # How long should we keep async lock (31 years)
          WAIT_TIMEOUT = 10_000_000_000

          private_constant :WAIT_TIMEOUT

          # @return [Karafka::Pro::Processing::ConsumerGroups::JobsQueue]
          def initialize
            super

            @in_waiting = Hash.new { |h, k| h[k] = [] }
            @locks = Hash.new { |h, k| h[k] = {} }
            @async_locking = false

            @statistics[:waiting] = 0
          end

          # Registers semaphore and a lock hash
          #
          # @param group_id [String]
          def register(group_id)
            super
            @mutex.synchronize do
              @locks[group_id]
            end
          end

          # Method that allows us to lock queue on a given subscription group without enqueuing a
          # job. This can be used when building complex schedulers that want to postpone enqueuing
          # before certain conditions are met.
          #
          # @param job [Jobs::Base] job used for locking
          def lock(job)
            @mutex.synchronize do
              group = @in_waiting[job.group_id]

              # This should never happen. Same job should not be locked twice
              raise(Errors::JobsQueueSynchronizationError, job.group_id) if group.include?(job)

              @statistics[:waiting] += 1

              group << job
            end
          end

          # Method for unlocking the given subscription group queue space that was locked with a
          # given job that was **not** added to the queue but used via `#lock`.
          #
          # @param job [Jobs::Base] job that locked the queue
          def unlock(job)
            @mutex.synchronize do
              if @in_waiting[job.group_id].delete(job)
                @statistics[:waiting] -= 1

                return
              end

              # This should never happen. It means there was a job being unlocked that was never
              # locked in the first place (or its group was already reset via `#clear`)
              raise(Errors::JobsQueueSynchronizationError, job.group_id)
            end
          end

          # Allows for explicit locking of the queue of a given subscription group.
          #
          # This can be used for cross-topic synchronization.
          #
          # @param group_id [String] id of the group we want to lock
          # @param lock_id [Object] unique id we want to use to identify our lock
          # @param timeout [Integer] number of ms how long this lock should be valid. Useful for
          #   auto-expiring locks used to delay further processing without explicit pausing on
          #   the consumer
          #
          # @note We do not raise `Errors::JobsQueueSynchronizationError` similar to `#lock` here
          #   because we want to have ability to prolong time limited locks
          def lock_async(group_id, lock_id, timeout: WAIT_TIMEOUT)
            return if @queue.closed?

            @async_locking = true

            @mutex.synchronize do
              @locks[group_id][lock_id] = monotonic_now + timeout

              # We need to tick so our new time sensitive lock can reload time constraints on sleep
              tick(group_id)
            end
          end

          # Allows for explicit unlocking of locked queue of a group
          # @param group_id [String] id of the group we want to unlock
          # @param lock_id [Object] unique id we want to use to identify our lock
          def unlock_async(group_id, lock_id)
            @mutex.synchronize do
              if @locks[group_id].delete(lock_id)
                tick(group_id)

                return
              end

              raise(Errors::JobsQueueSynchronizationError, [group_id, lock_id])
            end
          end

          # Clears the processing states for a provided group. Useful when a recovery happens and we
          # need to clean up state but only for a given subscription group.
          #
          # @param group_id [String]
          def clear(group_id)
            @mutex.synchronize do
              @in_processing[group_id].clear

              @statistics[:waiting] -= @in_waiting[group_id].size
              @in_waiting[group_id].clear
              @locks[group_id].clear
              # Recompute the async-locking fast-path flag from the remaining groups rather than
              # forcing it off: this clear is per subscription group (run on that group's recovery)
              # and must not disable async locks still held by other groups
              @async_locking = @locks.any? { |_group_id, locks| locks.any? }

              # We unlock it just in case it was blocked when clearing started
              tick(group_id)
            end
          end

          # @param group_id [String]
          #
          # @return [Boolean] tell us if we have anything in the processing (or for processing) from
          # a given group.
          def empty?(group_id)
            @mutex.synchronize do
              @in_processing[group_id].empty? &&
                @in_waiting[group_id].empty? &&
                !locked_async?(group_id)
            end
          end

          # Blocks when there are things in the queue in a given group and waits until all the
          #   blocking jobs from a given group are completed or any of the locks times out
          # @param group_id [String] id of the group in which jobs we're interested.
          # @see `Karafka::Processing::ConsumerGroups::JobsQueue`
          #
          # @note Because checking that async locking is on happens on regular ticking, first lock
          #   on a group can take up to one tick. That is expected.
          #
          # @note This implementation takes into consideration temporary async locks that can
          #   happen. Thanks to the fact that we use the minimum lock time as a timeout, we do not
          #   have to wait a whole ticking period to unlock async locks.
          #
          # @note Reads the async locks under the lock because `#lock_async` adds keys to the same
          #   Hash and `#locked_async?` deletes expired ones. Reading them unlocked can raise on
          #   the listener thread on JRuby.
          def wait(group_id)
            # Drain stale `#tick` signals up front: for non-blocking/LRJ jobs and released async
            # locks (both Pro-only) `#wait?` can be false from the start, so the loop below - the
            # only other consumer - never runs and signals would otherwise accumulate unbounded.
            # Safe without locking as `#wait` runs only on the single listener thread that owns
            # (and has already registered) this group.
            semaphore = @semaphores.fetch(group_id)
            semaphore.pop(timeout: 0) until semaphore.empty?

            return super unless @async_locking

            # We do not generalize this flow because this one is more expensive as it has to
            # allocate extra objects. That's why we only use it when locks are actually in use
            base_interval = tick_interval / 1_000.0

            while wait?(group_id)
              yield if block_given?

              wait_times = @mutex.synchronize do
                now = monotonic_now

                @locks[group_id].values.map! do |lock_time|
                  # Convert ms to seconds, seconds are required by Ruby queue engine
                  (lock_time - now) / 1_000
                end
              end

              wait_times.delete_if(&:negative?)
              wait_times << base_interval

              @semaphores.fetch(group_id).pop(timeout: wait_times.min)
            end
          end

          private

          # Tells us if given group is locked
          #
          # @param group_id [String] id of the group in which we're interested.
          # @return [Boolean] true if there are any active locks on the group, otherwise false
          def locked_async?(group_id)
            return false unless @async_locking

            group = @locks[group_id]

            return false if group.empty?

            now = monotonic_now

            group.delete_if { |_, wait_timeout| wait_timeout < now }

            !group.empty?
          end

          # @param group_id [String] id of the group in which jobs we're interested.
          # @return [Boolean] should we keep waiting or not
          # @note We do not wait for non-blocking jobs. Their flow should allow for `poll` running
          #   as they may exceed `max.poll.interval`
          # @note Reads under the lock because workers change the same Arrays and Hashes, and
          #   `#locked_async?` deletes expired locks from the Hash that `#lock_async` writes to
          def wait?(group_id)
            @mutex.synchronize do
              !@in_processing[group_id].all?(&:non_blocking?) ||
                !@in_waiting[group_id].all?(&:non_blocking?) ||
                locked_async?(group_id)
            end
          end
        end
      end
    end
  end
end
