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
    module Cli
      class ParallelSegments < Karafka::Cli::Base
        # Base class for all the parallel segments related operations
        class Base
          include Helpers::Colorize

          # @param options [Hash] cli flags options
          # @option options [Array<String>] :groups consumer group names to work with
          def initialize(options)
            @options = options
          end

          private

          # @return [Hash]
          attr_reader :options

          # Returns consumer groups for parallel segments with which we should be working
          #
          # @return [Hash{String => Array<Karafka::Routing::ConsumerGroups::Group>}] hash with all
          #   parallel consumer groups as values and names of segments origin consumer group as key.
          def applicable_groups
            requested_groups = options[:groups] || []

            # Parallel segments are a consumer-group feature. Share groups (KIP-932) do not
            # respond to the parallel-segments API, so they are not applicable here
            workable_groups = Karafka::App
              .routes
              .consumer_groups
              .select(&:parallel_segments?)
              .group_by(&:segment_origin)

            # Use all if none provided
            return workable_groups if requested_groups.empty?

            applicable_groups = {}

            requested_groups.each do |requested_group|
              workable_group = workable_groups[requested_group]

              if workable_group
                applicable_groups[requested_group] = workable_group
              else
                raise(
                  Karafka::Errors::ConsumerGroupNotFoundError,
                  "Consumer group #{requested_group} was not found"
                )
              end
            end

            applicable_groups
          end

          # Collects the offsets for the segment origin consumer group and the parallel segments
          # consumers groups. We use segment origin group offsets as a baseline for the
          # distribution and use existing (if any) parallel segments groups offsets for validations.
          #
          # @param segment_origin [String] name of the origin consumer group
          # @param segments [Array<Karafka::Routing::ConsumerGroups::Group>]
          # @return [Hash] fetched offsets for all the group topics for all the groups
          def collect_offsets(segment_origin, segments)
            topics_names = segments.first.topics.map(&:name)
            groups = [segment_origin, segments.map(&:name)].flatten

            groups_with_topics = groups
              .to_h { |name| [name, topics_names] }

            lags_with_offsets = Karafka::Admin.read_lags_with_offsets(
              groups_with_topics
            )

            lags_with_offsets.each do |_group_name, topics|
              topics.each do |_topic_name, partitions|
                partitions.transform_values! { |details| details[:offset] }
              end
            end

            lags_with_offsets
          end

          # Changes the offsets of a consumer group. Kafka accepts it only when the consumer group
          # has no active members, so we say what to do when it has some.
          #
          # @param group_name [String] consumer group name
          # @param alignments [Hash] topics with partitions and their target offsets
          # @raise [Karafka::Errors::CommandValidationError] when the group has active members
          def seek_consumer_group(group_name, alignments)
            Karafka::Admin.seek_consumer_group(group_name, alignments)
          rescue Karafka::Errors::ConsumerGroupNotEmptyError
            raise(
              Karafka::Errors::CommandValidationError,
              "Consumer group #{red(group_name)} has active members. Stop them and try again"
            )
          end
        end
      end
    end
  end
end
