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
    module Actions
      module Queries
        # Committed offsets, lags and live state of consumer groups, per topic and partition
        class Lags < Read
          action_name "lags"
          description(
            "Committed offset and lag per consumer group, topic and partition " \
            "(-1 when nothing was committed), with the consumer group state and the member " \
            "the partition is assigned to. Covers the routed consumer groups and all the " \
            "consumer groups in the cluster (topics with committed offsets), not the share groups"
          )
          sources :broker

          returns(
            :group_id,
            :consumer_group_state,
            :topic_name,
            :partition,
            :offset_committed,
            :lag_committed,
            member: %i[member_id client_id host]
          )

          arg :group_id, type: :string, description: "Consumer group id"
          arg :topic_name, type: :string, description: "Topic name"
          paginated

          # @param group_id [String, nil] consumer group to limit results to
          # @param topic_name [String, nil] topic to limit results to
          # @param page [Integer, nil] page number
          # @param per_page [Integer, nil] page size
          # @return [Base::Output] lags page
          # @raise [Errors::NotFoundError] when the consumer group or the topic is neither routed
          #   nor in the cluster
          def call(group_id: nil, topic_name: nil, page: nil, per_page: nil)
            partition_counts = nil

            if topic_name && !routed_topic?(topic_name)
              partition_counts = read_partition_counts

              raise(Errors::NotFoundError, topic_name) unless partition_counts.key?(topic_name)
            end

            routed, unrouted = groups_with_topics(group_id, topic_name)

            # Admin reads all the routed consumer groups when given none, so we must not ask
            # when the filters match nothing
            lags = routed.empty? ? {} : admin.read_lags_with_offsets(routed)

            unless unrouted.empty?
              partition_counts ||= read_partition_counts
              lags = lags.merge(unrouted_lags(unrouted, partition_counts))
            end

            paginate(build_rows(lags), page: page, per_page: per_page)
          end

          private

          # @param topic_name [String] name of the topic
          # @return [Boolean] is the topic in the routing, also of a share group
          def routed_topic?(topic_name)
            Karafka::App.routes.any? do |group|
              group.topics.any? { |topic| topic.name == topic_name }
            end
          end

          # @return [Hash{String => Integer}] partition counts of all the topics in the cluster
          def read_partition_counts
            admin.cluster_info.topics.to_h do |topic|
              [topic[:topic_name], topic[:partition_count]]
            end
          end

          # @param lags [Hash] lags and offsets per consumer group, topic and partition
          # @return [Array<Hash>] sorted rows with the live state
          def build_rows(lags)
            return [] if lags.empty?

            states, members = live_state(lags.keys)
            rows = []

            lags.each do |group_id, topics|
              topics.each do |topic_name, partitions|
                partitions.each do |partition, details|
                  rows << {
                    group_id: group_id,
                    consumer_group_state: states[group_id],
                    topic_name: topic_name,
                    partition: partition,
                    offset_committed: details[:offset],
                    lag_committed: details[:lag],
                    member: members.dig(group_id, topic_name, partition)
                  }
                end
              end
            end

            rows.sort_by! { |row| row.values_at(:group_id, :topic_name, :partition) }
          end

          # @param group_id [String, nil] consumer group to limit results to
          # @param topic_name [String, nil] topic to limit results to
          # @return [Array(Hash, Hash)] routed consumer groups with topics to check and the other
          #   consumer groups with their committed offsets per topic and partition
          # @raise [Errors::NotFoundError] when the consumer group does not exist
          def groups_with_topics(group_id, topic_name)
            routed = Karafka::App.routes.consumer_groups.to_h do |group|
              [group.id, group.topics.map(&:name)]
            end

            if group_id
              return [{ group_id => topic_name ? [topic_name] : routed[group_id] }, {}] if routed.key?(group_id)

              committed = read_unrouted(group_id)
              # An explicit pair gets rows also when nothing was committed
              committed = { topic_name => committed.fetch(topic_name, {}) } if topic_name

              return [{}, committed.empty? ? {} : { group_id => committed }]
            end

            unrouted = admin.list_consumer_groups.map { |group| group[:group_id] } - routed.keys
            # We keep these offsets, so we do not fetch them again per consumer group for lags
            committed = unrouted.empty? ? {} : admin.read_committed_offsets(unrouted)

            if topic_name
              routed.transform_values! { |topics| topics & [topic_name] }
              committed.transform_values! { |topics| topics.slice(topic_name) }
            end

            [
              routed.reject { |_, topics| topics.empty? },
              committed.reject { |_, topics| topics.empty? }
            ]
          end

          # @param group_id [String] consumer group that is not routed
          # @return [Hash{String => Hash{Integer => Integer}}] its committed offsets per topic and
          #   partition
          # @raise [Errors::NotFoundError] when the consumer group is not in the cluster
          def read_unrouted(group_id)
            committed = admin.read_committed_offsets([group_id]).fetch(group_id)

            return committed unless committed.empty?

            # Only a consumer group without committed offsets may not exist
            exists = admin.list_consumer_groups.any? { |group| group[:group_id] == group_id }

            exists ? committed : raise(Errors::NotFoundError, group_id)
          end

          # Builds lags of consumer groups that are not routed from their committed offsets, with
          # one request for the latest offsets of all their partitions
          #
          # @param committed [Hash{String => Hash{String => Hash{Integer => Integer}}}] committed
          #   offsets per consumer group, topic and partition
          # @param partition_counts [Hash{String => Integer}] partition counts of the cluster topics
          # @return [Hash] lags and offsets per consumer group, topic and partition, in the format
          #   of `Admin#read_lags_with_offsets` (-1 for partitions without an offset)
          def unrouted_lags(committed, partition_counts)
            topics = committed.values.flat_map(&:keys).uniq & partition_counts.keys
            latest = topics.empty? ? {} : admin.read_latest_offsets(
              topics.to_h { |topic| [topic, Array.new(partition_counts[topic]) { |i| i }] }
            )

            committed.transform_values do |topics_offsets|
              topics_offsets.to_h do |topic, offsets|
                partitions = Array.new(partition_counts.fetch(topic, 0)) do |partition|
                  offset = offsets[partition]
                  high = latest.dig(topic, partition)
                  lag = (offset && high) ? high - offset : -1

                  [partition, { offset: offset || -1, lag: lag }]
                end

                [topic, partitions.to_h]
              end
            end
          end

          # @param group_ids [Array<String>] consumer groups to describe
          # @return [Array(Hash, Hash)] state per consumer group and the member each partition is
          #   assigned to, per consumer group, topic and partition
          def live_state(group_ids)
            states = {}
            members = {}

            # Described consumer groups come in the order of the ids. We use the requested ids
            # because librdkafka returns them as binary strings
            group_ids.zip(admin.describe_consumer_groups(group_ids)).each do |group_id, group|
              states[group_id] = group[:state].to_s

              group[:members].each do |member|
                details = member.slice(:member_id, :client_id, :host)

                member[:assignment].each do |topic, partitions|
                  partitions.each do |partition|
                    ((members[group_id] ||= {})[topic] ||= {})[partition] = details
                  end
                end
              end
            end

            [states, members]
          end
        end
      end
    end
  end
end
