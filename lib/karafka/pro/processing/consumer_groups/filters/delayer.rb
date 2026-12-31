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
        module Filters
          # A filter that allows us to delay processing by pausing until time is right.
          class Delayer < Base
            # @param delay [Integer] ms delay / minimum age of each message we want to process
            def initialize(delay)
              super()

              @delay = delay
            end

            # Removes too young messages
            #
            # @param messages [Array<Karafka::Messages::Message>]
            def apply!(messages)
              @applied = false
              @cursor = nil

              # Time on message is in seconds with ms precision, so we need to convert the ttl that
              # is in ms to this format. A delay that is not an exact binary fraction of a second
              # leaves a Rational subsecond on the border and every comparison against it allocates.
              # Round down to ms: it keeps the result for ms-precise timestamps, up would not.
              border = (Time.now.utc - (@delay / 1_000.0)).floor(3)

              messages.delete_if do |message|
                too_young = message.timestamp > border

                if too_young
                  @applied = true

                  @cursor ||= message
                end

                @applied
              end
            end

            # @return [Integer] timeout delay in ms
            def timeout
              return 0 unless @cursor

              timeout = (@delay / 1_000.0) - (::Time.now.utc - @cursor.timestamp)

              (timeout <= 0) ? 0 : timeout * 1_000
            end

            # @return [Symbol] action to take on post-filtering
            def action
              return Actions.skip unless applied?

              (timeout <= 0) ? Actions.seek : Actions.pause
            end
          end
        end
      end
    end
  end
end
