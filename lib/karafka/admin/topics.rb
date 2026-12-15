# frozen_string_literal: true

module Karafka
  class Admin
    # Topic administration operations
    # Provides methods to manage Kafka topics including creation, deletion, reading, and
    # introspection
    class Topics < Admin
      class << self
        # @param topic_name [String, Symbol] topic name
        # @param partition [Integer] partition
        # @param count [Integer] how many messages we want to get at most
        # @param start_offset [Integer, Time] offset from which we should start
        # @param settings [Hash] kafka extra settings (optional)
        # @see #read
        def read(topic_name, partition, count, start_offset = -1, settings = {})
          new.read(topic_name, partition, count, start_offset, settings)
        end

        # @param topic_name [String] topic name
        # @param partition_count [Integer] number of partitions for this topic
        # @param replication_factor [Integer] number of replicas
        # @param topic_config [Hash] topic config details as described in the
        #   `base topic configuration`))
        # @param validate_only [Boolean] should the broker only validate the request
        # @param operation_timeout_ms [Integer, nil] broker operation timeout
        # @param request_timeout_ms [Integer, nil] request timeout
        # @param braceless_topic_config [Hash] topic config details given without braces
        # @option braceless_topic_config [String] any topic config name, e.g. `"cleanup.policy"`
        # @see #create
        def create(
          topic_name,
          partition_count,
          replication_factor,
          topic_config = {},
          validate_only: false,
          operation_timeout_ms: nil,
          request_timeout_ms: nil,
          **braceless_topic_config
        )
          new.create(
            topic_name,
            partition_count,
            replication_factor,
            topic_config,
            validate_only: validate_only,
            operation_timeout_ms: operation_timeout_ms,
            request_timeout_ms: request_timeout_ms,
            **braceless_topic_config
          )
        end

        # @param topic_name [String] topic name
        # @see #delete
        def delete(topic_name)
          new.delete(topic_name)
        end

        # @param topic_name [String] topic name
        # @param partition_count [Integer] total number of partitions we expect to end up with
        # @param validate_only [Boolean] should the broker only validate the request
        # @param operation_timeout_ms [Integer, nil] broker operation timeout
        # @param request_timeout_ms [Integer, nil] request timeout
        # @see #create_partitions
        def create_partitions(
          topic_name,
          partition_count,
          validate_only: false,
          operation_timeout_ms: nil,
          request_timeout_ms: nil
        )
          new.create_partitions(
            topic_name,
            partition_count,
            validate_only: validate_only,
            operation_timeout_ms: operation_timeout_ms,
            request_timeout_ms: request_timeout_ms
          )
        end

        # @param name_or_hash [String, Symbol, Hash] topic name or hash with topics and partitions
        # @param partition [Integer, nil] partition (nil when using hash format)
        # @see #read_watermark_offsets
        def read_watermark_offsets(name_or_hash, partition = nil)
          new.read_watermark_offsets(name_or_hash, partition)
        end

        # @param topic_name [String] name of the topic we're interested in
        # @see #info
        def info(topic_name)
          new.info(topic_name)
        end

        # @param topic_partition_offsets [Hash{String => Array<Hash>}] topics with partition specs
        # @param isolation_level [Integer, nil] optional isolation level constant
        # @see #read_partition_offsets
        def read_partition_offsets(topic_partition_offsets, isolation_level: nil)
          new.read_partition_offsets(topic_partition_offsets, isolation_level: isolation_level)
        end

        # @param topic_partition_offsets [Hash{String => Array<Hash>}] topics with partition specs
        # @see #delete_records
        def delete_records(topic_partition_offsets)
          new.delete_records(topic_partition_offsets)
        end

        # @param topic_names [String, Array<String>] topic or topics to describe
        # @param include_authorized_operations [Boolean] should we also fetch the operations
        #   this client is authorized to perform on the topics
        # @see #describe
        def describe(*topic_names, include_authorized_operations: false)
          new.describe(*topic_names, include_authorized_operations: include_authorized_operations)
        end
      end

      # Allows us to read messages from the topic
      #
      # @param topic_name [String, Symbol] topic name
      # @param partition [Integer] partition
      # @param count [Integer] how many messages we want to get at most
      # @param start_offset [Integer, Time] offset from which we should start. If -1 is provided
      #   (default) we will start from the latest offset. If time is provided, the appropriate
      #   offset will be resolved. A time beyond the last message yields no messages. If
      #   negative beyond -1 is provided, we move backwards more.
      # @param settings [Hash] kafka extra settings (optional)
      #
      # @return [Array<Karafka::Messages::Message>] array with messages
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when the topic name has a null byte
      def read(topic_name, partition, count, start_offset = -1, settings = {})
        validate_topic_names!([topic_name])

        messages = []
        tpl = Rdkafka::Consumer::TopicPartitionList.new
        low_offset, high_offset = nil
        time_based = start_offset.is_a?(Time)

        with_consumer(settings) do |consumer|
          # Convert the time offset (if needed)
          start_offset = resolve_offset(consumer, topic_name.to_s, partition, start_offset)

          low_offset, high_offset = consumer.query_watermark_offsets(topic_name, partition)

          if start_offset.negative?
            start_offset = if time_based
              # A negative result of time resolution means there is no message at or after the
              # requested time. It must not fall into the numeric relative form below (which
              # would return the newest messages, all older than requested): starting at the
              # high watermark yields the correct empty result
              high_offset
            else
              # Select offset dynamically if -1 or less and move backwards with the negative
              # offset, allowing to start from N messages back from high-watermark
              high_offset - count - start_offset.abs + 1
            end
          end

          start_offset = low_offset if start_offset.negative?

          # Build the requested range - since first element is on the start offset we need to
          # subtract one from requested count to end up with expected number of elements
          requested_range = (start_offset..(start_offset + count - 1))
          # Establish theoretical available range. Note, that this does not handle cases related
          # to log retention or compaction
          available_range = (low_offset..(high_offset - 1))
          # Select only offset that we can select. This will remove all the potential offsets
          # that are below the low watermark offset
          possible_range = requested_range.select { |offset| available_range.include?(offset) }

          start_offset = possible_range.first
          count = possible_range.size

          tpl.add_topic_and_partitions_with_offsets(topic_name, partition => start_offset)
          consumer.assign(tpl)

          # We should poll as long as we don't have all the messages that we need or as long as
          # we do not read all the messages from the topic
          loop do
            # If we've got as many messages as we've wanted stop
            break if messages.size >= count

            message = consumer.poll(200)

            next unless message

            # If the message we've got is beyond the requested range, stop
            break unless possible_range.include?(message.offset)

            messages << message
          rescue Rdkafka::RdkafkaError => e
            # End of partition
            break if e.code == :partition_eof

            raise e
          end
        end

        # Use topic from routes if we can match it or create a dummy one
        # Dummy one is used in case we cannot match the topic with routes. This can happen
        # when admin API is used to read topics that are not part of the routing
        topic = Karafka::Routing::Router.find_or_initialize_by_name(topic_name)

        messages.map! do |message|
          Messages::Builders::Message.call(
            message,
            topic,
            Time.now
          )
        end
      end

      # Creates Kafka topic with given settings
      #
      # @param topic_name [String] topic name
      # @param partition_count [Integer] number of partitions we expect
      # @param replication_factor [Integer] number of replicas
      # @param topic_config [Hash] topic config details as described here:
      #   https://kafka.apache.org/documentation/#topicconfigs
      # @param validate_only [Boolean] when true, the broker only validates the request and does
      #   not create the topic
      # @param operation_timeout_ms [Integer, nil] how long the broker waits for the topic creation
      #   to complete before it responds (librdkafka default when nil)
      # @param request_timeout_ms [Integer, nil] overall request timeout (librdkafka default when
      #   nil)
      # @param braceless_topic_config [Hash] topic config details given without braces, e.g.
      #   `create("t", 1, 1, "cleanup.policy" => "compact")`, merged into `topic_config`
      # @option braceless_topic_config [String] any topic config name, e.g. `"cleanup.policy"`
      #
      # @return [void]
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when the topic name has a null byte
      #
      # @example Check that a topic could be created without creating it
      #   Karafka::Admin::Topics.create("events", 6, 3, validate_only: true)
      def create(
        topic_name,
        partition_count,
        replication_factor,
        topic_config = {},
        validate_only: false,
        operation_timeout_ms: nil,
        request_timeout_ms: nil,
        **braceless_topic_config
      )
        validate_topic_names!([topic_name])

        topic_config = topic_config.merge(braceless_topic_config) unless braceless_topic_config.empty?

        with_admin do |admin|
          handler = admin.create_topic(
            topic_name,
            partition_count,
            replication_factor,
            topic_config,
            validate_only: validate_only,
            operation_timeout_ms: operation_timeout_ms,
            request_timeout_ms: request_timeout_ms
          )

          # A validated topic is never created, so there is no result to wait for
          next handler.wait(max_wait_timeout_ms: max_wait_time_ms) if validate_only

          with_re_wait(
            -> { handler.wait(max_wait_timeout_ms: max_wait_time_ms) },
            -> { names.include?(topic_name) }
          )
        end
      end

      # Deletes a given topic
      #
      # @param topic_name [String] topic name
      #
      # @return [void]
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when the topic name has a null byte
      def delete(topic_name)
        validate_topic_names!([topic_name])

        with_admin do |admin|
          handler = admin.delete_topic(topic_name)

          with_re_wait(
            -> { handler.wait(max_wait_timeout_ms: max_wait_time_ms) },
            -> { !names.include?(topic_name) }
          )
        end
      end

      # Creates more partitions for a given topic
      #
      # @param topic_name [String] topic name
      # @param partition_count [Integer] total number of partitions we expect to end up with
      # @param validate_only [Boolean] when true, the broker only validates the request and does
      #   not add the partitions
      # @param operation_timeout_ms [Integer, nil] how long the broker waits for the partitions to
      #   be created before it responds (librdkafka default when nil)
      # @param request_timeout_ms [Integer, nil] overall request timeout (librdkafka default when
      #   nil)
      #
      # @return [void]
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when the topic name has a null byte
      def create_partitions(
        topic_name,
        partition_count,
        validate_only: false,
        operation_timeout_ms: nil,
        request_timeout_ms: nil
      )
        validate_topic_names!([topic_name])

        with_admin do |admin|
          handler = admin.create_partitions(
            topic_name,
            partition_count,
            validate_only: validate_only,
            operation_timeout_ms: operation_timeout_ms,
            request_timeout_ms: request_timeout_ms
          )

          # Validated partitions are never added, so there is no result to wait for
          next handler.wait(max_wait_timeout_ms: max_wait_time_ms) if validate_only

          with_re_wait(
            -> { handler.wait(max_wait_timeout_ms: max_wait_time_ms) },
            -> { info(topic_name).fetch(:partition_count) >= partition_count }
          )
        end
      end

      # Fetches the watermark offsets for a given topic partition or multiple topics and partitions
      #
      # @param name_or_hash [String, Symbol, Hash] topic name or hash with topics and partitions
      # @param partition [Integer, nil] partition number
      #   (required when first param is topic name)
      #
      # @return [Array<Integer, Integer>, Hash] when querying single partition returns array with
      #   low and high watermark offsets, when querying multiple returns nested hash
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when any topic name has a null byte
      #
      # @example Query single partition
      #   Karafka::Admin::Topics.read_watermark_offsets('events', 0)
      #   # => [0, 100]
      #
      # @example Query specific partitions across multiple topics
      #   Karafka::Admin::Topics.read_watermark_offsets(
      #     { 'events' => [0, 1], 'logs' => [0] }
      #   )
      #   # => {
      #   #   'events' => {
      #   #     0 => [0, 100],
      #   #     1 => [0, 150]
      #   #   },
      #   #   'logs' => {
      #   #     0 => [0, 50]
      #   #   }
      #   # }
      def read_watermark_offsets(name_or_hash, partition = nil)
        # Normalize input to hash format
        topics_with_partitions = partition ? { name_or_hash => [partition] } : name_or_hash

        validate_topic_names!(topics_with_partitions.keys)

        low_specs = {}
        high_specs = {}

        topics_with_partitions.each do |topic, partitions|
          low_specs[topic] = partitions.map { |p| { partition: p, offset: :earliest } }
          high_specs[topic] = partitions.map { |p| { partition: p, offset: :latest } }
        end

        lows = {}
        highs = {}

        with_admin do |admin|
          admin.list_offsets(low_specs).wait(max_wait_timeout_ms: max_wait_time_ms).offsets.each do |r|
            (lows[r[:topic]] ||= {})[r[:partition]] = r[:offset]
          end
          admin.list_offsets(high_specs).wait(max_wait_timeout_ms: max_wait_time_ms).offsets.each do |r|
            (highs[r[:topic]] ||= {})[r[:partition]] = r[:offset]
          end
        end

        result = Hash.new { |h, k| h[k] = {} }
        topics_with_partitions.each do |topic, partitions|
          partitions.each do |partition_id|
            result[topic][partition_id] = [lows.dig(topic.to_s, partition_id), highs.dig(topic.to_s, partition_id)]
          end
        end

        # Return single array for single partition query, hash for multiple
        partition ? result.dig(name_or_hash, partition) : result
      end

      # Queries partition offsets by specification using the Kafka ListOffsets admin API.
      #
      # This is a lower-level, more flexible alternative to `#read_watermark_offsets`. The key
      # differences are:
      #
      # - Transactional correctness: `read_watermark_offsets` always returns the high-watermark
      #   offset, which includes messages from uncommitted or in-flight transactions. A
      #   `READ_COMMITTED` consumer will never see those messages, so lag calculated from the
      #   high-watermark is overstated on transactionally-produced topics. Passing
      #   `isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED` here
      #   returns the Last Stable Offset (LSO) - the highest offset a `READ_COMMITTED` consumer
      #   would actually reach - giving accurate lag figures.
      #
      # - `:max_timestamp` spec: returns the offset of the message with the highest timestamp
      #   in the partition. Not available via watermarks.
      #
      # - Leader epoch: the response includes `leader_epoch`, which can be used to detect
      #   stale metadata or fencing conditions.
      #
      # - Admin API: operates through the admin client rather than a consumer connection.
      #
      # For non-transactional topics, `:latest` here and `read_watermark_offsets` high-watermark
      # return the same value.
      #
      # @param topic_partition_offsets [Hash{String => Array<Hash>}] hash with topic names as keys
      #   and arrays of partition specs as values. Each spec must have:
      #   - `:partition` [Integer] the partition number
      #   - `:offset` [Symbol, Integer] `:earliest`, `:latest`, `:max_timestamp`, or an Integer
      #     timestamp in milliseconds (returns the first offset at or after that timestamp)
      #   Each partition may appear at most once per call.
      # @param isolation_level [Integer, nil] optional isolation level constant. Pass
      #   `Karafka::Admin::IsolationLevels::READ_COMMITTED` to get the LSO instead of the
      #   high-watermark for `:latest` queries on transactionally-produced topics.
      #
      # @return [Array<Hash>] array of result hashes, each containing:
      #   - `:topic` [String]
      #   - `:partition` [Integer]
      #   - `:offset` [Integer]
      #   - `:timestamp` [Integer] (-1 when not applicable)
      #   - `:leader_epoch` [Integer, nil]
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when any topic name has a null byte
      # @raise [Rdkafka::RdkafkaError] on per-partition errors or connection issues
      #
      # @note The specs must be passed as an explicit hash (in curly braces). Ruby parses a
      #   brace-less trailing hash as keyword arguments, and since this method takes an
      #   `isolation_level:` keyword, such a call raises an `ArgumentError` about a missing
      #   positional argument.
      #
      # @example Query earliest offset for partition 0 and latest for partition 1
      #   Karafka::Admin::Topics.read_partition_offsets(
      #     {
      #       'events' => [
      #         { partition: 0, offset: :earliest },
      #         { partition: 1, offset: :latest }
      #       ]
      #     }
      #   )
      #   # => [
      #   #   { topic: 'events', partition: 0, offset: 0, timestamp: -1, leader_epoch: nil },
      #   #   { topic: 'events', partition: 1, offset: 100, timestamp: -1, leader_epoch: nil }
      #   # ]
      #
      # @example Get LSO (Last Stable Offset) for accurate lag on transactional topics
      #   Karafka::Admin::Topics.read_partition_offsets(
      #     { 'events' => [{ partition: 0, offset: :latest }] },
      #     isolation_level: Karafka::Admin::IsolationLevels::READ_COMMITTED
      #   )
      #
      # @example Find offset at a specific point in time
      #   Karafka::Admin::Topics.read_partition_offsets(
      #     { 'events' => [{ partition: 0, offset: 1_700_000_000_000 }] }
      #   )
      def read_partition_offsets(topic_partition_offsets, isolation_level: nil)
        validate_topic_names!(topic_partition_offsets.keys)

        with_admin do |admin|
          handle = admin.list_offsets(topic_partition_offsets, isolation_level: isolation_level)
          handle.wait(max_wait_timeout_ms: max_wait_time_ms).offsets
        end
      end

      # Deletes all messages in the given partitions below the given offsets by moving their low
      # watermark (log start offset) forward. The programmatic equivalent of
      # `kafka-delete-records.sh`.
      #
      # @param topic_partition_offsets [Hash{String => Array<Hash>}] hash with topic names as keys
      #   and arrays of partition specs as values. Each spec must have:
      #   - `:partition` [Integer] the partition number
      #   - `:offset` [Integer, Symbol] messages below this offset are deleted (the message at
      #     this offset is kept), or `:end` to delete all the messages currently in the partition
      #
      # @return [Array<Hash>] array of result hashes, each containing:
      #   - `:topic` [String]
      #   - `:partition` [Integer]
      #   - `:offset` [Integer] the new low watermark offset of the partition
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when any topic name has a null byte
      # @raise [Rdkafka::RdkafkaTopicPartitionListError] on a per-partition error (e.g.
      #   `offset_out_of_range` when the offset is above the high watermark). Its message names
      #   the failed topic and partition and its `#topic_partition_list` holds the result (new
      #   low watermark or error) of every requested partition
      # @raise [Rdkafka::RdkafkaError] on connection issues
      #
      # @note This operation is destructive and irreversible. Deleted messages cannot be
      #   recovered.
      #
      # @note When deleting from many partitions, a failure on one of them does not stop the
      #   deletion on the others. The error is raised once all of them were processed.
      #
      # @example Delete messages below offset 100 in partition 0 and all messages in partition 1
      #   Karafka::Admin::Topics.delete_records(
      #     {
      #       'events' => [
      #         { partition: 0, offset: 100 },
      #         { partition: 1, offset: :end }
      #       ]
      #     }
      #   )
      #   # => [
      #   #   { topic: 'events', partition: 0, offset: 100 },
      #   #   { topic: 'events', partition: 1, offset: 250 }
      #   # ]
      def delete_records(topic_partition_offsets)
        validate_topic_names!(topic_partition_offsets.keys)

        report = with_admin do |admin|
          admin
            .delete_records(topic_partition_offsets)
            .wait(max_wait_timeout_ms: max_wait_time_ms)
        end

        report.offsets.to_h.flat_map do |topic, partitions|
          partitions.map do |partition|
            unless partition.err.zero?
              raise Rdkafka::RdkafkaTopicPartitionListError.new(
                partition.err,
                report.offsets,
                "Error deleting records for partition #{partition.partition} of '#{topic}'"
              )
            end

            { topic: topic, partition: partition.partition, offset: partition.offset }
          end
        end
      end

      # Returns basic topic metadata
      #
      # @param topic_name [String] name of the topic we're interested in
      # @return [Hash] topic metadata info hash
      # @raise [Karafka::Errors::InvalidConfigurationError] when the topic name has a null byte
      # @raise [Rdkafka::RdkafkaError] `unknown_topic_or_part` if requested topic is not found
      #
      # @note This query is much more efficient than doing a full `#cluster_info` + topic lookup
      #   because it does not have to query for all the topics data but just the topic we're
      #   interested in
      def info(topic_name)
        validate_topic_names!([topic_name])

        with_admin do |admin|
          admin
            .metadata(topic_name)
            .topics
            .find { |topic| topic[:topic_name] == topic_name }
        end
      end

      # Describes topics: their topic ids and partitions with their leaders and replicas.
      #
      # A topic that cannot be described (e.g. it does not exist) does not fail the whole call.
      # Its entry carries the `:error` instead.
      #
      # @param topic_names [String, Array<String>] name of the topic to describe or a list of
      #   them. Multiple topics are described in one request.
      # @param include_authorized_operations [Boolean] should we also fetch the operations this
      #   client is authorized to perform on the topics
      #
      # @return [Array<Hash>] topics details in the order of `topic_names`, each with:
      #   - `:name` [String] the topic name
      #   - `:topic_id` [String, nil] the topic id (base64), `nil` when the topic could not be
      #     described
      #   - `:internal` [Boolean] whether it is an internal topic (e.g. `__consumer_offsets`)
      #   - `:partitions` [Array<Hash>] each with `:partition` [Integer], `:leader` [Hash, nil],
      #     `:replicas` [Array<Hash>] and `:isr` [Array<Hash>], where brokers are
      #     `{ id:, host:, port:, rack: }`
      #   - `:authorized_operations` [Array<Symbol>, nil] operations this client is authorized to
      #     perform on the topic (e.g. `:read`, `:write`), `nil` unless requested
      #   - `:error` [Rdkafka::RdkafkaError, nil] why the topic could not be described (e.g.
      #     `unknown_topic_or_part`), `nil` on success
      #
      # @note Even if you request one topic, the result is always an array.
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when any topic name has a null byte
      #
      # @example Describe a topic
      #   Karafka::Admin::Topics.describe('events').first
      #   # => {
      #   #   name: 'events',
      #   #   topic_id: '7zVJlh/2SuKCqPUdnbl9nQ',
      #   #   internal: false,
      #   #   partitions: [
      #   #     {
      #   #       partition: 0,
      #   #       leader: { id: 1, host: '127.0.0.1', port: 9092, rack: 'rack-1' },
      #   #       replicas: [{ id: 1, host: '127.0.0.1', port: 9092, rack: 'rack-1' }],
      #   #       isr: [{ id: 1, host: '127.0.0.1', port: 9092, rack: 'rack-1' }]
      #   #     }
      #   #   ],
      #   #   authorized_operations: nil,
      #   #   error: nil
      #   # }
      #
      # @example Find the topics that do not exist
      #   Karafka::Admin.describe_topics(%w[events orders])
      #     .select { |topic| topic[:error] }
      #     .map { |topic| topic[:name] }
      def describe(*topic_names, include_authorized_operations: false)
        topic_names = topic_names.flatten

        return [] if topic_names.empty?

        validate_topic_names!(topic_names)

        report = with_admin do |admin|
          admin
            .describe_topics(
              topic_names.uniq,
              include_authorized_operations: include_authorized_operations
            )
            .wait(max_wait_timeout_ms: max_wait_time_ms)
        end

        described = report.topics.to_h do |topic|
          [
            topic[:name],
            {
              name: topic[:name],
              topic_id: topic[:topic_id],
              internal: topic[:is_internal],
              partitions: topic[:partitions],
              authorized_operations: map_authorized_operations(topic[:authorized_operations]),
              error: topic[:error]
            }
          ]
        end

        topic_names.map { |topic_name| described.fetch(topic_name) }
      end

      private

      # @return [Array<String>] topics names
      def names
        cluster_info.topics.map { |topic| topic.fetch(:topic_name) }
      end

      # Resolves the offset if offset is in a time format. Otherwise returns the offset without
      # resolving.
      # @param consumer [::Rdkafka::Consumer]
      # @param topic_name [String, Symbol] expected topic name
      # @param partition [Integer]
      # @param offset [Integer, Time]
      # @return [Integer] expected offset
      def resolve_offset(consumer, topic_name, partition, offset)
        if offset.is_a?(Time)
          tpl = Rdkafka::Consumer::TopicPartitionList.new
          tpl.add_topic_and_partitions_with_offsets(
            topic_name, partition => offset
          )

          real_offsets = consumer.offsets_for_times(tpl)
          detected_offset = real_offsets
            .to_h
            .fetch(topic_name)
            .find { |p_data| p_data.partition == partition }

          detected_offset&.offset || raise(Errors::InvalidTimeBasedOffsetError)
        else
          offset
        end
      end
    end
  end
end
