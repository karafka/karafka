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
    module Admin
      # Dead letter queue operations
      # Provides methods to copy (replay) messages from a dead letter queue topic back to the topic
      # they came from or to any other topic
      class DeadLetterQueues < Karafka::Admin
        # How many messages we dispatch in one go
        BATCH_SIZE = 1_000

        # Header with the number of times a message was copied out of a dead letter queue
        REPLAY_COUNT_HEADER = "replay_count"

        # Strategy that dispatches messages to the DLQ and defines their origin headers
        DLQ_STRATEGY = Processing::ConsumerGroups::Strategies::Dlq::Default

        private_constant :BATCH_SIZE, :REPLAY_COUNT_HEADER, :DLQ_STRATEGY

        class << self
          # @param topic_name [String] dead letter queue topic name
          # @param target_topic_name [String, nil] topic to copy messages to
          # @param partitions [Array<Integer>, nil] partitions to copy from (all when nil)
          # @param start_offset [Integer, Time] offset (inclusive) or time from which to copy
          # @param end_offset [Integer, nil] offset (exclusive) until which to copy
          # @param producer [WaterDrop::Producer, nil] producer to dispatch with
          # @see #copy
          def copy(
            topic_name,
            target_topic_name: nil,
            partitions: nil,
            start_offset: 0,
            end_offset: nil,
            producer: nil
          )
            new.copy(
              topic_name,
              target_topic_name: target_topic_name,
              partitions: partitions,
              start_offset: start_offset,
              end_offset: end_offset,
              producer: producer
            )
          end
        end

        # Copies messages of a dead letter queue topic to a target topic, so they can be processed
        # again.
        #
        # Each message is dispatched with its raw payload and key. When the message carries the
        # Pro DLQ `source_topic` header and no `target_topic_name` is given, it is dispatched to
        # its `source_topic` and `source_partition`. The Pro DLQ `source_*` headers are removed,
        # the other headers are kept and the `replay_count` header is incremented, so a message
        # that fails again and is copied again can be detected as a replay loop.
        #
        # @param topic_name [String] dead letter queue topic name
        # @param target_topic_name [String, nil] topic to copy all the messages to. When nil, each
        #   message is copied to its Pro DLQ `source_topic` header
        # @param partitions [Array<Integer>, nil] unique partitions to copy from. All when nil
        # @param start_offset [Integer, Time] offset (inclusive) or time from which to copy in each
        #   partition. Defaults to the first available message. An offset below the low watermark
        #   starts at the low watermark
        # @param end_offset [Integer, nil] offset (exclusive) until which to copy in each partition.
        #   When nil, the high watermark offset at the time of the call is used, so messages
        #   that land in the dead letter queue during the copy are not copied
        # @param producer [WaterDrop::Producer, nil] producer to dispatch with. `Karafka.producer`
        #   when nil. Required when the admin uses a custom `kafka` configuration, as
        #   `Karafka.producer` dispatches to the app cluster
        #
        # @return [Integer] number of copied messages
        #
        # @raise [Errors::SourceTopicMissingError] when no `target_topic_name` is given
        #   and a message has no `source_topic` header. Messages of the batch in which this
        #   happens are not dispatched, messages of earlier batches are
        #
        # @note The OSS DLQ dispatches only the payload, without the key, the headers or the
        #   source topic, so its messages need `target_topic_name` and are copied without a key
        #   and original headers.
        #
        # @note The copy is not atomic. A failure in the middle leaves earlier batches dispatched.
        #
        # @note Messages are streamed with `Karafka::Pro::Iterator` using the admin `kafka`
        #   configuration, also when the admin has an `external_client`.
        #
        # @note Unless the `kafka` configuration sets `isolation.level` to `read_uncommitted`,
        #   the copy reads with `read_committed` (librdkafka's default), so an open transaction
        #   limits it to the last stable offset. A range that goes past the first open
        #   transaction copies only the messages before it, so the returned count is lower. A
        #   partition whose start offset is at or past the last stable offset copies 0 and the
        #   copy does not wait for the transaction to end. To copy the messages held back, run
        #   the copy again when the transaction has ended, once per partition: `partitions` set
        #   to one partition and a `start_offset` past the messages already copied from it.
        #
        # @example Copy all messages of a Pro DLQ topic back to their source topics
        #   Karafka::Pro::Admin::DeadLetterQueues.copy('events_dlq')
        #
        # @example Copy a range of messages of one partition to a given topic
        #   Karafka::Pro::Admin::DeadLetterQueues.copy(
        #     'events_dlq',
        #     target_topic_name: 'events',
        #     partitions: [0],
        #     start_offset: 100,
        #     end_offset: 200
        #   )
        def copy(
          topic_name,
          target_topic_name: nil,
          partitions: nil,
          start_offset: 0,
          end_offset: nil,
          producer: nil
        )
          Contracts::Copy.new.validate!(
            {
              topic_name: topic_name,
              target_topic_name: target_topic_name,
              partitions: partitions,
              start_offset: start_offset,
              end_offset: end_offset,
              producer: producer,
              custom_kafka: !@custom_kafka.empty?
            },
            Karafka::Errors::InvalidArgumentError
          )

          watermarks = start_offsets = stable_offsets = nil
          producer ||= Karafka.producer
          with_admin do |admin|
            topics = Karafka::Admin::Topics.new(kafka: @custom_kafka, external_client: admin)
            partitions ||= topics.info(topic_name).fetch(:partitions).map { |p| p.fetch(:partition_id) }

            watermarks = topics.read_watermark_offsets({ topic_name => partitions }).fetch(topic_name)
            start_offsets = resolve_start_offsets(topics, topic_name, partitions, start_offset)
            # Read the last stable offset after the high watermarks. On a busy topic the high
            # watermark grows while the copy runs. Reading the last stable offset first and the high
            # watermark after it could drop a range whose start is between the two: the messages from
            # that start to the new high watermark are readable, but the older last stable offset
            # would sit before them and look like an open transaction holds the start back.
            latest_specs = partitions.map { |partition| { partition: partition, offset: :latest } }
            stable_offsets = topics
              .read_partition_offsets(
                { topic_name => latest_specs },
                isolation_level: isolation_level
              )
              .to_h { |result| [result.fetch(:partition), result.fetch(:offset)] }
          end
          ranges = {}

          partitions.each do |partition|
            low_offset, high_offset = watermarks.fetch(partition)
            first_offset = [start_offsets.fetch(partition) || high_offset, low_offset].max
            last_offset = end_offset ? [end_offset, high_offset].min : high_offset
            stable_offset = stable_offsets.fetch(partition)

            # Drop a range that starts at or past the last stable offset. A start past it would make
            # the iterator wait for the open transaction that holds the last stable offset back, and
            # a start at it has no committed message to read, so both copy 0 and return at once.
            next unless first_offset < last_offset && first_offset < stable_offset

            ranges[partition] = [first_offset, last_offset]
          end

          return 0 if ranges.empty?

          stream(topic_name, ranges, target_topic_name, producer)
        end

        private

        # @param topics [Karafka::Admin::Topics] topics admin to read with
        # @param topic_name [String] dead letter queue topic name
        # @param partitions [Array<Integer>] partitions to copy from
        # @param start_offset [Integer, Time] offset or time from which to copy
        # @return [Hash{Integer => Integer, nil}] start offset per partition, nil when no message
        #   exists at or after the given time
        def resolve_start_offsets(topics, topic_name, partitions, start_offset)
          return partitions.to_h { |partition| [partition, start_offset] } if start_offset.is_a?(Integer)

          timestamp = (start_offset.to_f * 1_000).to_i
          specs = partitions.map { |partition| { partition: partition, offset: timestamp } }

          topics
            .read_partition_offsets({ topic_name => specs })
            .to_h { |result| [result.fetch(:partition), result.fetch(:offset).negative? ? nil : result.fetch(:offset)] }
        end

        # Streams the given offset ranges with one iterator and dispatches them in batches
        #
        # @param topic_name [String] dead letter queue topic name
        # @param ranges [Hash{Integer => Array<Integer>}] start offset (inclusive) and end offset
        #   (exclusive) per partition
        # @param target_topic_name [String, nil] topic to copy to
        # @param producer [WaterDrop::Producer] producer to dispatch with
        # @return [Integer] number of copied messages
        def stream(topic_name, ranges, target_topic_name, producer)
          iterator = Karafka::Pro::Iterator.new(
            { topic_name => ranges.transform_values(&:first) },
            settings: { "auto.offset.reset": "beginning" }.merge(@custom_kafka)
          )

          batch = []
          copied = 0

          iterator.each do |message|
            end_offset = ranges.fetch(message.partition).last

            # A gap (compaction, aborted transactions) can take us past the end offset
            if message.offset >= end_offset
              iterator.stop_current_partition
              next
            end

            batch << build_message(message, target_topic_name)
            iterator.stop_current_partition if message.offset == end_offset - 1

            next if batch.size < BATCH_SIZE

            producer.produce_many_sync(batch)
            copied += batch.size
            batch = []
          end

          producer.produce_many_sync(batch) unless batch.empty?

          copied + batch.size
        end

        # @param message [Karafka::Messages::Message] dead letter queue message
        # @param target_topic_name [String, nil] topic to copy to
        # @return [Hash] message to dispatch
        def build_message(message, target_topic_name)
          headers = message.raw_headers.dup
          source_topic = headers[DLQ_STRATEGY::SOURCE_TOPIC_HEADER]

          unless target_topic_name || source_topic
            raise(
              Errors::SourceTopicMissingError,
              "#{message.topic}/#{message.partition}/#{message.offset}"
            )
          end

          dispatched = {
            topic: target_topic_name || source_topic,
            payload: message.raw_payload,
            headers: headers
          }

          dispatched[:key] = message.raw_key if message.raw_key

          if source_topic
            source_partition = headers[DLQ_STRATEGY::SOURCE_PARTITION_HEADER]
            dispatched[:partition] = source_partition.to_i if !target_topic_name && source_partition

            DLQ_STRATEGY::SOURCE_HEADERS.each { |header| headers.delete(header) }
          end

          headers[REPLAY_COUNT_HEADER] = (headers[REPLAY_COUNT_HEADER].to_i + 1).to_s

          dispatched
        end
      end
    end
  end
end
