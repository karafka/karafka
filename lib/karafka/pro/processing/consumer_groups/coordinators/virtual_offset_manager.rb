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
              # offset => group of its first occurrence (same as a scan with `index`)
              @locations = {}
              # offset => position in its group of its first occurrence
              @positions = {}
              # all the `@marked` keys, sorted. `nil` when a new key was added or a key was reset
              @sorted = nil
              # index in `@sorted` of the first not yet marked offset
              @cursor = 0
              # group => last position already walked by `#mark` (all marked up to it)
              @walked = {}.compare_by_identity
              # group => { offset => true } for walked offsets that have no (falsy) metadata yet
              @unset = {}.compare_by_identity
              # was `false` (not only `nil`) ever given as metadata
              @false_metadata = false
              # an offset was registered more than once: marks walk the whole prefix as before
              @overlap = false
            end

            # Clears the manager for a next collective operation
            def clear
              @groups.clear
              @offsets_metadata.clear
              @current_offset_metadata = nil
              @marked.clear
              @real_offset = -1
              @locations.clear
              @positions.clear
              @sorted = nil
              @cursor = 0
              @walked.clear
              @unset.clear
              @false_metadata = false
              @overlap = false
            end

            # Registers an offset group coming from one virtual consumer. In order to move the real
            # underlying offset accordingly, we need to make sure to track the virtual consumers
            # offsets groups independently and only materialize the end result.
            #
            # @param offsets_group [Array<Integer>] offsets from one virtual consumer
            #
            # @note VP registers the disjoint per-VP slices of one batch after `#clear`, so each
            #   offset is in one group and each mark walks only the new positions of its group.
            #   When an offset is registered again, marks walk the whole group prefix as before
            #   until the next `#clear`: same results, the old per-mark cost.
            def register(offsets_group)
              @groups << offsets_group

              offsets_group.each_index do |position|
                offset = offsets_group[position]
                @marked[offset] = false

                if @locations.key?(offset)
                  @overlap = true
                else
                  @locations[offset] = offsets_group
                  @positions[offset] = position
                end
              end

              @sorted = nil
            end

            # Marks given message as marked (virtually consumed).
            # We mark given message offset and other earlier offsets from the same group as done
            # and we can refresh our real offset representation based on that as it might have
            # changed to a newer real offset.
            # @param message [Karafka::Messages::Message] message coming from VP we want to mark
            # @param offset_metadata [String, nil] offset metadata. `nil` if none
            def mark(message, offset_metadata)
              offset = message.offset

              # Store metadata when we materialize the most stable offset
              @offsets_metadata[offset] = offset_metadata
              @current_offset_metadata = offset_metadata

              group = @locations[offset]
              position = @positions[offset]

              # This case can happen when someone uses MoM and wants to mark message from a previous
              # batch as consumed. We can add it, since the real offset refresh will point to it
              unless group
                group = [offset]
                position = 0
                @groups << group
                @locations[offset] = group
                @positions[offset] = position
                @sorted = nil
              end

              if @overlap
                # An offset is in more than one group: `@walked` and `@unset` track positions in
                # the offset's first group only, so walk the whole prefix as before
                0.upto(position) do |index|
                  markable_offset = group[index]
                  # Set previous messages metadata offset as the offset of higher one for overwrites
                  # unless a different metadata were set explicitely
                  @offsets_metadata[markable_offset] ||= offset_metadata
                  @marked[markable_offset] = true
                end
              else
                @false_metadata = true if offset_metadata == false
                walked = @walked.fetch(group, -1)
                unset = @unset[group]

                if position <= walked
                  if offset_metadata
                    unset&.delete(offset)
                  else
                    (unset ||= @unset[group] = {})[offset] = true
                  end
                end

                # Offsets up to `walked` are marked already: from them only the ones without metadata
                # can change (`||=`), and only to a different value than the one they have
                if unset && !unset.empty? && (offset_metadata || @false_metadata)
                  unset.delete_if do |unset_offset, _|
                    next false if @positions[unset_offset] > position

                    @offsets_metadata[unset_offset] = offset_metadata
                    offset_metadata ? true : false
                  end
                end

                # Mark all previous messages from the same group also as virtually consumed
                (walked + 1).upto(position) do |index|
                  markable_offset = group[index]
                  # Set previous messages metadata offset as the offset of higher one for overwrites
                  # unless a different metadata were set explicitely
                  @marked[markable_offset] = true

                  next if @offsets_metadata[markable_offset] ||= offset_metadata

                  (unset ||= @unset[group] = {})[markable_offset] = true
                end

                @walked[group] = position if position > walked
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

              @groups.each do |group|
                group.each do |offset|
                  next if offset > message.offset

                  @offsets_metadata[offset] = offset_metadata
                  @marked[offset] = true
                  track_unset(offset, offset_metadata)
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

            # Keeps the walked offsets without metadata in sync after a direct metadata assignment
            # @param offset [Integer]
            # @param offset_metadata [String, nil]
            def track_unset(offset, offset_metadata)
              group = @locations[offset]
              position = @positions[offset]

              return if position > @walked.fetch(group, -1)

              if offset_metadata
                @unset[group]&.delete(offset)
              else
                (@unset[group] ||= {})[offset] = true
              end
            end

            # Recomputes the biggest possible real offset we can have.
            # It picks the biggest offset that has uninterrupted stream of virtually marked as
            # consumed because this will be the collective offset.
            #
            # @note Offsets only move from not marked to marked between registrations, so the first
            #   not marked offset in the sorted order only moves forward and we resume from it. We
            #   sort again only when a key was added or reset.
            def materialize_real_offset
              unless @sorted
                @sorted = @marked.keys.sort
                @cursor = 0
              end

              size = @sorted.size
              @cursor += 1 while @cursor < size && @marked[@sorted[@cursor]]

              @real_offset = @sorted[@cursor - 1] if @cursor.positive?
              @real_offset = (@sorted.first - 1) if @real_offset.negative?
            end
          end
        end
      end
    end
  end
end
