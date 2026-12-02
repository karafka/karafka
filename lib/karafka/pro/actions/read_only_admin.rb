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
      # Facade exposing only the reading part of `Karafka::Admin`. Read actions get this
      # instead of `Karafka::Admin`, so they cannot change the cluster state.
      class ReadOnlyAdmin
        # @return [Hash] cluster id, controller and brokers
        def describe_cluster
          Karafka::Admin.describe_cluster
        end

        # @return [Rdkafka::Metadata] cluster metadata info
        def cluster_info
          Karafka::Admin.cluster_info
        end

        # @param topics_with_partitions [Hash{String => Array<Integer>}] topics with partitions
        # @return [Hash{String => Hash{Integer => Array<Integer>}}] low and high watermarks
        def read_watermark_offsets(topics_with_partitions)
          Karafka::Admin.read_watermark_offsets(topics_with_partitions)
        end

        # @param topic_name [String] name of the topic
        # @return [Array<Karafka::Admin::Configs::Config>] topic configs
        def describe_topic_configs(topic_name)
          resource = Karafka::Admin::Configs::Resource.new(type: :topic, name: topic_name)

          Karafka::Admin::Configs.describe(resource).first.configs
        end

        # @param topic_name [String] name of the topic
        # @param partition [Integer] partition
        # @param count [Integer] how many messages to read
        # @param start_offset [Integer] offset to start from. Negative reads the newest messages
        # @return [Array<Karafka::Messages::Message>] messages
        def read_topic(topic_name, partition, count, start_offset)
          Karafka::Admin.read_topic(topic_name, partition, count, start_offset)
        end

        # @return [Array<Hash>] consumer groups in the cluster with their states
        def list_consumer_groups
          Karafka::Admin.list_consumer_groups
        end

        # @param group_ids [Array<String>] consumer groups to describe
        # @return [Array<Hash>] consumer groups with their states and members
        def describe_consumer_groups(group_ids)
          Karafka::Admin.describe_consumer_groups(group_ids)
        end

        # @param group_ids [Array<String>] consumer groups to read
        # @return [Hash{String => Hash{String => Hash{Integer => Integer}}}] committed offsets per
        #   consumer group, topic and partition
        def read_committed_offsets(group_ids)
          Karafka::Admin.read_committed_offsets(group_ids)
        end

        # @param topics_with_partitions [Hash{String => Array<Integer>}] topics with partitions
        # @return [Hash{String => Hash{Integer => Integer}}] latest offset per topic and partition.
        #   Under `read_committed` (default) it is the last stable offset, as for lags read by
        #   `#read_lags_with_offsets`
        def read_latest_offsets(topics_with_partitions)
          kafka = Karafka::Admin.app_kafka.merge(Karafka::Admin.admin_kafka)
          level = if kafka.fetch(:"isolation.level", "read_committed").to_s == "read_uncommitted"
            Karafka::Admin::IsolationLevels::READ_UNCOMMITTED
          else
            Karafka::Admin::IsolationLevels::READ_COMMITTED
          end

          specs = topics_with_partitions.transform_values do |partitions|
            partitions.map { |partition| { partition: partition, offset: :latest } }
          end

          Karafka::Admin
            .read_partition_offsets(specs, isolation_level: level)
            .each_with_object({}) do |result, offsets|
              (offsets[result[:topic]] ||= {})[result[:partition]] = result[:offset]
            end
        end

        # @param groups_with_topics [Hash{String => Array<String>}] consumer groups with topics
        # @return [Hash] lags and offsets per consumer group, topic and partition
        def read_lags_with_offsets(groups_with_topics = {})
          Karafka::Admin.read_lags_with_offsets(groups_with_topics, active_topics_only: false)
        end
      end
    end
  end
end
