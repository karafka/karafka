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
          # Expirer for removing too old messages.
          # It never moves offsets in any way and does not impact the processing flow. It always
          # runs the `Actions.skip` action.
          class Expirer < Base
            include Helpers::ConfigImporter.new(
              monitor: %i[monitor]
            )

            # @param ttl [Integer] maximum age of a message (in ms)
            # @param topic [Karafka::Routing::Topic] topic for which we filter
            # @param partition [Integer] partition for which we filter
            # @param dispatch_to [String, nil] topic to which expired messages are forwarded
            def initialize(ttl, topic, partition, dispatch_to = nil)
              super()

              @ttl = ttl
              @topic = topic
              @partition = partition
              @dispatch_to = dispatch_to
              @pending = dispatch_to ? [] : nil
              @forwarded = dispatch_to ? Set.new : nil
            end

            # @return [Array<Karafka::Messages::Message>, nil] expired messages of the current batch
            #   that still need to be forwarded to the `dispatch_to` topic or nil without
            #   `dispatch_to`
            attr_reader :pending

            # Removes too old messages and instruments `filtering.expired` when any were removed
            #
            # @param messages [Array<Karafka::Messages::Message>]
            # @note Each run reports what it removed, so messages fetched again (after a retry,
            #   a rebalance or a seek) are reported again
            def apply!(messages)
              @applied = false
              size = messages.size
              first = nil
              last = nil

              # Time on message is in seconds with ms precision, so we need to convert the ttl that
              # is in ms to this format
              border = Time.now.utc - (@ttl / 1_000.to_f)

              if @dispatch_to
                @pending.clear
                # Offsets below the batch start are behind the consumer position and will not be
                # fetched again in this assignment
                batch_start = messages.first&.offset
                @forwarded.delete_if { |offset| offset < batch_start } if batch_start
              end

              messages.delete_if do |message|
                too_old = message.timestamp < border

                if too_old
                  first ||= message
                  last = message

                  # Retries and filter seeks fetch the same messages again in one assignment
                  @pending << message if @dispatch_to && !@forwarded.include?(message.offset)
                end

                too_old
              end

              return unless first

              @applied = true

              monitor.instrument(
                "filtering.expired",
                caller: self,
                topic: @topic.name,
                partition: @partition,
                subscription_group: @topic.subscription_group,
                count: size - messages.size,
                first_offset: first.offset,
                last_offset: last.offset,
                ttl: @ttl,
                dispatch_to: @dispatch_to
              )
            end

            # Registers messages as forwarded, so they are not forwarded again when fetched again
            # in the same assignment
            #
            # @param messages [Array<Karafka::Messages::Message>] forwarded messages
            def forwarded!(messages)
              messages.each { |message| @forwarded << message.offset }
              @pending.clear
            end

            # @return [nil] this filter does not deal with timeouts
            def timeout
              nil
            end
          end
        end
      end
    end
  end
end
