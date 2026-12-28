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
        module Coordinators
          # Manager that keeps track of our offsets with the virtualization layer that are local
          # to given partition assignment. It allows for easier offset management for virtual
          # virtual partition cases as it provides us ability to mark as consumed and move the
          # real offset behind as expected.
          #
          # @note We still use the regular coordinator "real" offset management as we want to have
          #   them as separated as possible because the real seek offset management is also used for
          #   pausing, filtering and others and should not be impacted by the virtual one
          #
          # @note This manager is **not** thread-safe by itself. It should operate from coordinator
          #   locked locations.
          class VirtualOffsetManager
            attr_reader :groups

            # @param topic_name [String]
            # @param partition [Integer]
            # @param offset_metadata_strategy [Symbol] what metadata should we select. That is,
            #   should we use the most recent or one picked from the offset that is going to be
            #   committed
            #
            # @note We need topic and partition because we use a seek message (virtual) for real
            #   offset management. We could keep real message reference but this can be memory
            #   consuming and not worth it.
            def initialize(topic_name, partition, offset_metadata_strategy)
              @topic = topic_name
              @partition = partition
              @groups = []
              @marked = {}
              @offsets_metadata = {}
              @real_offset = -1
              @offset_metadata_strategy = offset_metadata_strategy
              @current_offset_metadata = nil
              # offset => first group that has it. Kept apart from the positions, so registering does
              # not allocate an array per offset
              @offsets_groups = {}
              # offset => its position in that first group
              @positions = {}
              # sorted offsets the real offset did not move past yet, `nil` when we need to rebuild
              @pending = nil
              # group => how many of its leading offsets are already marked
              @marked_counts = Hash.new(0).compare_by_identity
              # group => how many of its leading offsets are already marked and have metadata
              @filled_counts = Hash.new(0).compare_by_identity
            end

            # Clears the manager for a next collective operation
            def clear
              @groups.clear
              @offsets_metadata.clear
              @current_offset_metadata = nil
              @marked.clear
              @real_offset = -1
              @offsets_groups.clear
              @positions.clear
              @pending = nil
              @marked_counts.clear
              @filled_counts.clear
            end

            # Registers an offset group coming from one virtual consumer. In order to move the real
            # underlying offset accordingly, we need to make sure to track the virtual consumers
            # offsets groups independently and only materialize the end result.
            #
            # @param offsets_group [Array<Integer>] offsets from one virtual consumer
            def register(offsets_group)
              @groups << offsets_group

              offsets_group.each_with_index do |offset, position|
                # Registering a marked offset again unmarks it, so groups need to be walked again
                if @marked[offset]
                  @marked_counts.clear
                  @filled_counts.clear
                end

                @marked[offset] = false

                next if @offsets_groups.key?(offset)

                @offsets_groups[offset] = offsets_group
                @positions[offset] = position
              end

              @pending = nil
            end

            # Marks given message as marked (virtually consumed).
            # We mark given message offset and other earlier offsets from the same group as done
            # and we can refresh our real offset representation based on that as it might have
            # changed to a newer real offset.
            # @param message [Karafka::Messages::Message] message coming from VP we want to mark
            # @param offset_metadata [String, nil] offset metadata. `nil` if none
            def mark(message, offset_metadata)
              offset = message.offset

              # This case can happen when someone uses MoM and wants to mark message from a previous
              # batch as consumed. We can add it, since the real offset refresh will point to it
              register([offset]) unless @offsets_groups.key?(offset)

              # Removing metadata leaves a gap that a later mark with metadata has to fill
              @filled_counts.clear if !offset_metadata && @offsets_metadata[offset]

              # Store metadata when we materialize the most stable offset
              @offsets_metadata[offset] = offset_metadata
              @current_offset_metadata = offset_metadata

              group = @offsets_groups[offset]
              position = @positions[offset]
              counts = offset_metadata ? @filled_counts : @marked_counts

              # Mark all previous messages from the same group also as virtually consumed, skipping
              # the leading ones for which this would not change anything
              counts[group].upto(position) do |index|
                # Set previous messages metadata offset as the offset of higher one for overwrites
                # unless a different metadata were set explicitly
                @offsets_metadata[group[index]] ||= offset_metadata
                @marked[group[index]] = true
                counts[group] = index + 1
              end

              # Recompute the real offset representation
              materialize_real_offset
            end

            # Mark all from all groups including the `message`.
            # Useful when operating in a collapsed state for marking
            # @param message [Karafka::Messages::Message]
            # @param offset_metadata [String, nil]
            def mark_until(message, offset_metadata)
              mark(message, offset_metadata)

              # The loop below may remove metadata from offsets of any group
              @filled_counts.clear unless offset_metadata

              @groups.each do |group|
                group.each do |offset|
                  next if offset > message.offset

                  @offsets_metadata[offset] = offset_metadata
                  @marked[offset] = true
                end
              end

              materialize_real_offset
            end

            # @return [Array<Integer>] Offsets of messages already marked as consumed virtually
            def marked
              @marked.select { |_, status| status }.map { |offset, _| offset }.sort
            end

            # Is there a real offset we can mark as consumed
            # @return [Boolean]
            def markable?
              !@real_offset.negative?
            end

            # @return [Array<Messages::Seek, String>] markable message for real offset marking and
            #   its associated metadata
            def markable
              raise Errors::InvalidRealOffsetUsageError unless markable?

              offset_metadata = case @offset_metadata_strategy
              when :exact
                # When the lowest-offset group is unmarked, the materialized real offset falls back
                # to `min - 1` (see #materialize_real_offset), an offset that was never registered
                # and thus has no metadata. Fall back to the current metadata instead of raising.
                @offsets_metadata.fetch(@real_offset, @current_offset_metadata)
              when :current
                @current_offset_metadata
              else
                raise Errors::UnsupportedCaseError, @offset_metadata_strategy
              end

              [
                Messages::Seek.new(
                  @topic,
                  @partition,
                  @real_offset
                ),
                offset_metadata
              ]
            end

            private

            # Recomputes the biggest possible real offset we can have.
            # It picks the biggest offset that has uninterrupted stream of virtually marked as
            # consumed because this will be the collective offset.
            def materialize_real_offset
              @pending ||= @marked.keys.sort
              @real_offset = @pending.shift while @marked[@pending.first]
              @real_offset = @pending.first - 1 if @real_offset.negative?
            end
          end
        end
      end
    end
  end
end
