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
          module Lrj
            # Long-Running Job enabled
            module Default
              include Strategies::Default

              # Pause for tops 31 years
              MAX_PAUSE_TIME = 1_000_000_000_000

              # Features for this strategy
              FEATURES = %i[
                long_running_job
              ].freeze

              # We always need to pause prior to doing any jobs for LRJ
              def handle_before_schedule_consume
                super

                # This ensures that when running LRJ with VP, things operate as expected run only
                # once for all the virtual partitions collectively
                coordinator.on_enqueued do
                  # Pause and continue with another batch in case of a regular resume.
                  # In case of an error, the `#retry_after_pause` will move the offset to the first
                  # message out of this batch.
                  pause(:consecutive, MAX_PAUSE_TIME, false)
                end
              end

              # LRJ standard flow after consumption
              def handle_after_consume
                coordinator.on_finished do |last_group_message|
                  if coordinator.success?
                    coordinator.pause_tracker.reset

                    return if coordinator.manual_pause?

                    mark_as_consumed(last_group_message) unless revoked?

                    unless revoked? || coordinator.manual_seek?
                      seek(seek_offset, false, reset_offset: false)
                    end

                    resume
                  else
                    # If processing failed, we need to pause
                    # For long running job this will overwrite the default never-ending pause and
                    # will cause the processing to keep going after the error backoff
                    retry_after_pause
                  end
                end
              end

              # We also need to pause prior to `#eofed`. It does not block the listener, so new data
              # would start `#consume` or another `#eofed` of this partition next to it
              def handle_before_schedule_eofed
                super

                # Each virtual partition has its own eofed job but one pause is enough for all
                return if coordinator.paused?

                pause(:consecutive, MAX_PAUSE_TIME, false)
                coordinator.start_eofed
              end

              # Runs the consumer `#eofed` method. The job is released in `#handle_after_eofed`
              def handle_eofed
                monitor.instrument("consumer.eof", caller: self)
                monitor.instrument("consumer.eofed", caller: self) do
                  eofed
                end
              end

              # Resumes after the last eofed job, without waiting for the listener to do it, as it
              # does it only after its current poll
              def handle_after_eofed
                coordinator.finish_eofed do
                  client.resume(topic.name, partition)
                end
              end

              # We do not un-pause on revokations for LRJ
              def handle_revoked
                coordinator.on_revoked do
                  # We do not want to resume on revocation in case of a LRJ.
                  # For LRJ we resume after the successful processing or do a backoff pause in case
                  # of a failure. Double non-blocking resume could cause problems in coordination.
                  coordinator.revoke
                end

                monitor.instrument("consumer.revoke", caller: self)
                monitor.instrument("consumer.revoked", caller: self) do
                  revoked
                end
              ensure
                coordinator.decrement(:revoked)
              end

              # Allows for LRJ to synchronize its work. It may be needed because LRJ can run
              # lifecycle events like revocation while the LRJ work is running and there may be a
              # need for a critical section.
              def synchronize(&)
                coordinator.shared_mutex.synchronize(&)
              end

              private

              # Resumes processing of the current topic partition
              #
              # @note The pause made for `#eofed` is not a user one. Resuming it would make
              #   librdkafka report the eof again and start another `#eofed` next to the running one
              def resume
                super unless coordinator.eofed_pause?
              end

              # Pauses the current topic partition and holds the pause tracker until the client
              # pause lands
              #
              # @param offset [Integer, Symbol] offset from which we want to restart the
              #   processing or `:consecutive` if we want to pause and continue without changing
              #   the consecutive offset (cursor position)
              # @param timeout [Integer, nil] how long in milliseconds do we want to pause or nil
              #   to use the default exponential pausing strategy defined for retries
              # @param manual_pause [Boolean] Flag to differentiate between user pause and
              #   system/strategy based pause
              #
              # @note A long-running job does not block the listener, so the listener can run
              #   before the client pause lands and resume the partition once the tracker expires:
              #   with a short timeout or after `#resume`. A client pause landing after that is
              #   never resumed, hence the tracker must not expire until then.
              def pause(offset, timeout = nil, manual_pause = true)
                pause_tracker = coordinator.pause_tracker
                timeout ||= pause_tracker.backoff_interval

                offset = nil if offset == :consecutive

                pause_tracker.hold

                begin
                  client.pause(topic.name, partition, offset, timeout)
                ensure
                  pause_tracker.pause(timeout)
                end

                # Indicate, that user took a manual action of pausing
                coordinator.manual_pause if manual_pause

                monitor.instrument(
                  "consumer.consuming.pause",
                  caller: self,
                  manual: manual_pause,
                  topic: topic.name,
                  partition: partition,
                  subscription_group: topic.subscription_group,
                  offset: offset,
                  timeout: timeout,
                  attempt: attempt
                )
              end
            end
          end
        end
      end
    end
  end
end
