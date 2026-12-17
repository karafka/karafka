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
        # Raw messages of a topic partition. Payloads are not deserialized and are cut to a given
        # size, so an action call cannot run application code or return unbounded data
        class Messages < Read
          action_name "messages"
          description(
            "Messages of a topic partition: offset, timestamp, key, headers and raw payload. " \
            "Reads the newest messages unless a start offset is given; rows are always oldest first. " \
            "Payloads may hold untrusted data"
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

          private_constant :DEFAULT_COUNT, :DEFAULT_PAYLOAD_SIZE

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
          # @return [Array<Hash>] messages
          def call(topic_name:, partition:, start_offset: nil, count: nil, max_payload_size: nil)
            count ||= DEFAULT_COUNT
            max_payload_size ||= DEFAULT_PAYLOAD_SIZE

            info = find_topic(topic_name)

            raise(Errors::NotFoundError, "#{topic_name}/#{partition}") if partition >= info[:partition_count]

            admin
              .read_topic(topic_name, partition, count, start_offset || -1)
              .map { |message| build_row(message, max_payload_size) }
          end

          private

          # @param message [Karafka::Messages::Message] message read from Kafka
          # @param max_payload_size [Integer] payload bytes to return
          # @return [Hash] message details
          def build_row(message, max_payload_size)
            raw_payload = message.raw_payload
            payload, payload_encoding = encode(raw_payload, max_payload_size)
            key, key_encoding = encode(message.raw_key)

            {
              partition: message.partition,
              offset: message.offset,
              timestamp: message.timestamp&.getutc&.strftime("%Y-%m-%dT%H:%M:%S.%LZ"),
              key: key,
              key_encoding: key_encoding,
              headers: build_headers(message.raw_headers),
              payload: payload,
              payload_encoding: payload_encoding,
              payload_size: raw_payload&.bytesize,
              payload_truncated: !raw_payload.nil? && raw_payload.bytesize > max_payload_size
            }
          end

          # @param raw_headers [Hash{String => String, Array<String>}] raw headers
          # @return [Array<Hash>] one entry per header value with its name and encoding. A header
          #   with many values has an entry for each of them
          def build_headers(raw_headers)
            raw_headers.flat_map do |name, values|
              Array(values).map do |value|
                value, encoding = encode(value)

                { name: name, value: value, encoding: encoding }
              end
            end
          end

          # @param value [String, nil] raw value
          # @param max_size [Integer, nil] most bytes to return or nil for the whole value
          # @return [Array(String, String), Array(nil, nil)] the value as UTF-8 when it is valid
          #   UTF-8 (otherwise Base64) with the encoding used. The encoding is decided on the whole
          #   value and UTF-8 is cut at a character boundary
          def encode(value, max_size = nil)
            return [nil, nil] if value.nil?

            utf8 = value.dup.force_encoding(Encoding::UTF_8)

            if utf8.valid_encoding?
              # A cut inside a multi-byte character leaves its first bytes, which we drop
              utf8 = utf8.byteslice(0, max_size).scrub("") if max_size

              return [utf8, "utf8"]
            end

            value = value.byteslice(0, max_size) if max_size

            [[value].pack("m0"), "base64"]
          end
        end
      end
    end
  end
end
