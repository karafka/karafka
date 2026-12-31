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
        # Namespace containing Pro out of the box filters used by various strategies
        module Filters
          # Throttler used to limit number of messages we can process in a given time interval
          # The tricky thing is, that even if we throttle on 100 messages, if we've reached 100, we
          # still need to indicate, that we throttle despite not receiving 101. Otherwise we will
          # not pause the partition and will fetch more data that we should not process.
          #
          # This is a special type of a filter that always throttles and makes us wait / seek if
          # anything is applied out.
          class Throttler < Base
            # @param limit [Integer] how many messages we can process in a given time
            # @param interval [Integer] interval in milliseconds for which we want to process
            def initialize(limit, interval)
              super()

              @limit = limit
              @interval = interval
              @requests = Hash.new { |h, k| h[k] = 0 }
            end

            # Limits number of messages to a range that we can process (if needed) and keeps track
            # of how many messages we've processed in a given time
            # @param messages [Array<Karafka::Messages::Message>] limits the number of messages to
            #   number we can accept in the context of throttling constraints
            def apply!(messages)
              @applied = false
              @cursor = nil
              @time = monotonic_now
              cutoff = @time - @interval
              oldest = nil
              values = 0

              @requests.delete_if do |timestamp, count|
                next true if timestamp <= cutoff

                oldest ||= timestamp
                values += count

                false
              end

              @oldest = oldest || @time
              accepted = 0

              messages.delete_if do |message|
                # +1 because of current
                @applied = (values + accepted + 1) > @limit

                @cursor = message if @applied && @cursor.nil?

                next true if @applied

                accepted += 1

                false
              end

              # An entry that accepted nothing frees no slot, so it must never be the oldest entry
              # that #timeout waits on.
              @requests[@time] += accepted if accepted.positive?
            end

            # @return [Symbol] action to take upon throttler reaching certain state
            def action
              if applied?
                timeout.zero? ? Actions.seek : Actions.pause
              else
                Actions.skip
              end
            end

            # @return [Integer] minimum number of milliseconds to wait before getting more messages
            #   so we are no longer throttled and so we can process at least one message
            #   (never shorter than a twentieth of the interval, counted from the last filtering
            #   run)
            def timeout
              # Each wake-up makes librdkafka fetch the partition again, so slots that free up
              # close together are used in one wake-up instead of one wake-up each.
              timeout = [@oldest + @interval, @time + @interval / 20].max - monotonic_now

              [timeout, 0].max
            end
          end
        end
      end
    end
  end
end
