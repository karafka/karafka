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
        # Builds copies of consumed messages for producing them to another topic with headers
        # describing their origin. Used by the DLQ and by forwarding of expired messages.
        module Forwarding
          # Header with the topic of the forwarded message
          SOURCE_TOPIC_HEADER = "source_topic"
          # Header with the partition of the forwarded message
          SOURCE_PARTITION_HEADER = "source_partition"
          # Header with the offset of the forwarded message
          SOURCE_OFFSET_HEADER = "source_offset"
          # Header with the consumer group that forwarded the message
          SOURCE_CONSUMER_GROUP_HEADER = "source_consumer_group"
          # Header with the original timestamp (ms since epoch) of the forwarded message
          SOURCE_TIMESTAMP_HEADER = "source_timestamp"

          class << self
            # @param message [Karafka::Messages::Message] message to forward
            # @param topic [Karafka::Routing::Topic] routing topic of the message
            # @param target_topic [String] topic to which the message goes
            # @return [Hash] message hash with the same key, payload and headers plus the source
            #   headers
            def build_message(message, topic, target_topic)
              source_partition = message.partition.to_s

              {
                topic: target_topic,
                key: message.raw_key,
                partition_key: source_partition,
                payload: message.raw_payload,
                headers: message.raw_headers.merge(
                  SOURCE_TOPIC_HEADER => topic.name,
                  SOURCE_PARTITION_HEADER => source_partition,
                  SOURCE_OFFSET_HEADER => message.offset.to_s,
                  SOURCE_CONSUMER_GROUP_HEADER => topic.group.id
                )
              }
            end
          end
        end
      end
    end
  end
end
