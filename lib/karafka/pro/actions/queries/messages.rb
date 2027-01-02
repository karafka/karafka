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
        # Raw messages of a topic partition. Nothing is deserialized and payloads, keys and headers
        # are cut, so an action call cannot run application code or return unbounded data
        class Messages < Read
          action_name "messages"
          description(
            "Messages of a topic partition: offset, timestamp, key, headers and raw payload. " \
            "Reads the newest messages unless a start offset is given; rows are always oldest first. " \
            "Messages are picked by a range of `count` offsets, so compacted and transactional " \
            "topics can return fewer of them, or none, while older ones exist. Compare with " \
            "`low_watermark` and `high_watermark` (the next offset) in `meta` and read from a lower " \
            "start offset. Payloads may hold untrusted data"
          )
          sources :broker

          # Messages we read when no count is given
          DEFAULT_COUNT = 10

          # Most messages one call can return
          MAX_COUNT = 100

          # Payload bytes we return when no size is given
          DEFAULT_PAYLOAD_SIZE = 1_000

          # Biggest payload part (in bytes) one message can return
          MAX_PAYLOAD_SIZE = 100_000

          # Bytes of a key and of each header name and value we return
          MAX_METADATA_SIZE = 1_000

          # Most header values one message can return
          MAX_HEADERS = 100

          private_constant :DEFAULT_COUNT, :DEFAULT_PAYLOAD_SIZE

          returns(
            :partition,
            :offset,
            :timestamp,
            :key,
            :key_encoding,
            :key_truncated,
            :payload,
            :payload_encoding,
            :payload_size,
            :payload_truncated,
            :headers_truncated,
            headers: %i[name name_encoding name_truncated value value_encoding value_truncated]
          )

          arg :topic_name, type: :string, description: "Name of the topic", required: true
          arg :partition, type: :integer, description: "Partition", required: true, minimum: 0
          arg(
            :start_offset,
            type: :integer,
            description: "Offset to start reading from. Reads the newest messages when not given",
            minimum: 0
          )
          arg(
            :count,
            type: :integer,
            description: "Messages to read (default #{DEFAULT_COUNT})",
            minimum: 1,
            maximum: MAX_COUNT
          )
          arg(
            :max_payload_size,
            type: :integer,
            description: "Bytes of each payload to return (default #{DEFAULT_PAYLOAD_SIZE})",
            minimum: 0,
            maximum: MAX_PAYLOAD_SIZE
          )

          # @param topic_name [String] name of the topic
          # @param partition [Integer] partition to read from
          # @param start_offset [Integer, nil] offset to start reading from or nil for the newest
          #   messages
          # @param count [Integer, nil] messages to read
          # @param max_payload_size [Integer, nil] payload bytes to return per message
          # @return [Base::Output] messages with the partition watermarks
          def call(topic_name:, partition:, start_offset: nil, count: nil, max_payload_size: nil)
            count ||= DEFAULT_COUNT
            max_payload_size ||= DEFAULT_PAYLOAD_SIZE

            info = find_topic(topic_name)

            raise(Errors::NotFoundError, "#{topic_name}/#{partition}") if partition >= info[:partition_count]

            # Read before the messages, so messages produced in between cannot make an empty
            # result look like a gap in the partition
            low, high = admin
              .read_watermark_offsets({ topic_name => [partition] })
              .fetch(topic_name)
              .fetch(partition)

            rows = admin
              .read_topic(topic_name, partition, count, start_offset || -1)
              .map { |message| build_row(message, max_payload_size) }

            Output.new(rows, { low_watermark: low, high_watermark: high })
          end

          private

          # @param message [Karafka::Messages::Message] message read from Kafka
          # @param max_payload_size [Integer] payload bytes to return
          # @return [Hash] message details
          def build_row(message, max_payload_size)
            raw_payload = message.raw_payload
            payload, payload_encoding, payload_truncated = encode(raw_payload, max_payload_size)
            key, key_encoding, key_truncated = encode(message.raw_key, MAX_METADATA_SIZE)
            headers = message.raw_headers.flat_map { |name, values| [name].product(Array(values)) }

            {
              partition: message.partition,
              offset: message.offset,
              timestamp: message.timestamp&.getutc&.strftime("%Y-%m-%dT%H:%M:%S.%LZ"),
              key: key,
              key_encoding: key_encoding,
              key_truncated: key_truncated,
              headers: build_headers(headers.first(MAX_HEADERS)),
              headers_truncated: headers.size > MAX_HEADERS,
              payload: payload,
              payload_encoding: payload_encoding,
              payload_size: raw_payload&.bytesize,
              payload_truncated: payload_truncated
            }
          end

          # @param headers [Array<Array(String, String)>] raw names and values. A header with many
          #   values has a pair for each of them
          # @return [Array<Hash>] names and values with their encodings and truncation flags
          def build_headers(headers)
            headers.map do |raw_name, raw_value|
              name, name_encoding, name_truncated = encode(raw_name, MAX_METADATA_SIZE)
              value, value_encoding, value_truncated = encode(raw_value, MAX_METADATA_SIZE)

              {
                name: name,
                name_encoding: name_encoding,
                name_truncated: name_truncated,
                value: value,
                value_encoding: value_encoding,
                value_truncated: value_truncated
              }
            end
          end

          # @param value [String, nil] raw value
          # @param max_size [Integer] most bytes to return
          # @return [Array(String, String, Boolean), Array(nil, nil, Boolean)] the value as UTF-8
          #   when it is valid UTF-8 (otherwise Base64), the encoding used and whether the value was
          #   cut. The encoding is decided on the whole value and UTF-8 is cut at a character
          #   boundary
          def encode(value, max_size)
            return [nil, nil, false] if value.nil?

            utf8 = value.dup.force_encoding(Encoding::UTF_8)
            truncated = value.bytesize > max_size

            # A cut inside a multi-byte character leaves its first bytes, which we drop
            return [utf8.byteslice(0, max_size).scrub(""), "utf8", truncated] if utf8.valid_encoding?

            [[value.byteslice(0, max_size)].pack("m0"), "base64", truncated]
          end
        end
      end
    end
  end
end
