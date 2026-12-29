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
        # Command that makes it easier for users to migrate from regular consumer groups to
        # the parallel segments consumers groups by automatically distributing offsets based on
        # the used "normal" consumer group.
        #
        # Takes the segments origin consumer group offsets for a given set of topics and
        # distributes those offsets onto the parallel segments consumer groups, so they can pick
        # up where the origin group left.
        #
        # To make sure users do not accidentally "re-distribute" their offsets from the original
        # consumer group after the parallel consumer groups had offsets assigned and started to
        # work, we check if the parallel groups have any offsets, if so unless forced we halt.
        #
        # @note This command does not remove the original consumer group from Kafka. We keep it
        #   just as a backup. User can remove it himself.
        #
        # @note Kafka has no atomic operations this is why we first collect all the data and run
        #   needed validations before applying offsets.
        class Distribute < Base
          # Runs the distribution process
          def call
            puts "Starting parallel segments distribution..."

            segments_count = applicable_groups.size

            if segments_count.zero?
              puts "#{red("No")} consumer groups with parallel segments configuration found"

              return
            end

            puts(
              "Found #{green(segments_count)} consumer groups with parallel segments configuration"
            )

            distributions = []

            applicable_groups.each do |segment_origin, segments|
              puts
              offsets = supervised("Collecting group #{yellow(segment_origin)} details") do
                collect_offsets(segment_origin, segments)
              end

              unless options.key?(:force)
                puts "Validating group #{yellow(segment_origin)} parallel segments..."
                validate!(offsets, segments)
              end

              puts "Distributing group #{yellow(segment_origin)} offsets..."
              distributions += distribute(offsets, segments)
            end

            distributions.each do |distribution|
              apply(distribution)
            end

            puts
            puts "Distribution completed #{green("successfully")}!"
          end

          private

          # Validates the current state of topics offsets assignments.
          # We want to make sure, that users do not run distribution twice, especially for a
          # parallel segments consumers group set that was already actively consumed. This is why
          # we check if there was any offsets already present in the parallel segments consumer
          # groups and if so, we raise an error. This can be disabled with `--force`.
          #
          # It prevents users from overwriting the already set segments distribution.
          # Adding new topics to the same parallel segments consumer group does not require us to
          # run this at all and on top of that users can always use `--consumer_groups` flag to
          # limit the groups that we will be operating here
          #
          # @param offsets [Hash]
          # @param segments [Array<Karafka::Routing::ConsumerGroups::Group>]
          def validate!(offsets, segments)
            segments_names = segments.map(&:name)

            offsets.each do |group_name, topics|
              next unless segments_names.include?(group_name)

              topics.each do |topic_name, partitions|
                partitions.each do |partition_id, offset|
                  next unless offset.to_i.positive?

                  raise(
                    Karafka::Errors::CommandValidationError,
                    "Parallel segment #{red(group_name)} already has offset #{red(offset)} " \
                    "set for #{red("#{topic_name}##{partition_id}")}"
                  )
                end
              end
            end
          end

          # Computes the offsets distribution for all the segments consumer groups so when user
          # migrates from one CG to parallel segments, those segments know where to start consuming
          # the data.
          #
          # @param offsets [Hash]
          # @param segments [Array<Karafka::Routing::ConsumerGroups::Group>]
          # @note This code does **not** apply the offsets, just computes their positions
          def distribute(offsets, segments)
            distributions = []
            segments_names = segments.map(&:name)

            offsets.each do |group_name, topics|
              next if segments_names.include?(group_name)

              distribution = {}

              topics.each do |topic_name, partitions|
                partitions.each do |partition_id, offset|
                  distribution[topic_name] ||= {}
                  distribution[topic_name][partition_id] = offset
                end
              end

              next if distribution.empty?

              segments_names.each do |segment_name|
                distributions << {
                  segment_name: segment_name,
                  distribution: distribution
                }
              end
            end

            distributions
          end

          # Takes the details of the distribution of offsets for a given segment and adjust the
          # starting offsets for all the consumer group topics based on the distribution.
          #
          # @param distribution [Hash]
          def apply(distribution)
            segment_name = distribution[:segment_name]
            alignments = distribution[:distribution]

            puts

            supervised(
              "Adjusting offsets of parallel segments consumer group: #{green(segment_name)}"
            ) do
              alignments.each do |topic_name, partitions|
                puts "  Topic #{green(topic_name)}:"

                partitions.each do |partition_id, offset|
                  puts "    Partition #{green(partition_id)}: starting offset #{green(offset)}"
                end
              end

              Karafka::Admin.seek_consumer_group(segment_name, alignments)
            rescue Karafka::Errors::ConsumerGroupNotEmptyError
              raise(
                Karafka::Errors::CommandValidationError,
                "Consumer group #{red(segment_name)} has active members. Stop them and try again"
              )
            end
          end
        end
      end
    end
  end
end
