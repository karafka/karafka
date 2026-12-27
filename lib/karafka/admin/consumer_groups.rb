# frozen_string_literal: true

module Karafka
  class Admin
    # Consumer group administration operations
    # Provides methods to manage Kafka consumer groups including offset management, migration, and
    # introspection
    class ConsumerGroups < Admin
      # 2010-01-01 00:00:00 - way before Kafka was released so no messages should exist prior to
      # this date
      # We do not use the explicit -2 librdkafka value here because we resolve this offset without
      # consuming data
      LONG_TIME_AGO = Time.at(1_262_300_400)

      # one day in seconds for future time reference
      DAY_IN_SECONDS = 60 * 60 * 24

      # Maps the numeric librdkafka consumer group state codes to cooked Ruby symbols so callers
      # never deal with the native enum. Anything we do not recognize normalizes to `:unknown`.
      CONSUMER_GROUP_STATES = {
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_UNKNOWN => :unknown,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_PREPARING_REBALANCE => :preparing_rebalance,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_COMPLETING_REBALANCE => :completing_rebalance,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_STABLE => :stable,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_DEAD => :dead,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_STATE_EMPTY => :empty
      }.freeze

      # Consumer group protocol types reported by `#describe`
      CONSUMER_GROUP_TYPES = {
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_UNKNOWN => :unknown,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_CLASSIC => :classic,
        Rdkafka::Bindings::RD_KAFKA_CONSUMER_GROUP_TYPE_CONSUMER => :consumer
      }.freeze

      # Consumer group describe errors that mean the coordinator is not ready yet, not that the
      # consumer group could not be described. They are transient (e.g. on a fresh cluster before
      # `__consumer_offsets` is loaded) and librdkafka returns them per consumer group without
      # retrying, so `#describe` retries them for up to `admin.max_retries_duration` instead of
      # failing.
      COORDINATOR_NOT_READY_ERRORS = %i[
        not_coordinator
        coordinator_load_in_progress
        coordinator_not_available
      ].freeze

      # Committed offsets fetch errors that are transient. On top of the coordinator ones,
      # `unstable_offset_commit` means a transaction that commits offsets for the consumer group
      # is still pending and the committed offsets become stable once it finishes.
      OFFSETS_FETCH_RETRYABLE_ERRORS = (
        COORDINATOR_NOT_READY_ERRORS + %i[unstable_offset_commit]
      ).freeze

      # Errors with which Kafka rejects an offsets change or a deletion of a consumer group that has
      # active members. Brokers reject a deletion with `non_empty_group` and an offsets change with
      # `unknown_member_id` per partition, as the change does not come from any of its members.
      CONSUMER_GROUP_NOT_EMPTY_ERRORS = %i[
        non_empty_group
        unknown_member_id
      ].freeze

      # Error with which Kafka rejects an offsets deletion for topics the consumer group is
      # subscribed to
      CONSUMER_GROUP_SUBSCRIBED_ERRORS = %i[
        group_subscribed_to_topic
      ].freeze

      private_constant(
        :LONG_TIME_AGO,
        :DAY_IN_SECONDS,
        :CONSUMER_GROUP_STATES,
        :CONSUMER_GROUP_TYPES,
        :COORDINATOR_NOT_READY_ERRORS,
        :OFFSETS_FETCH_RETRYABLE_ERRORS,
        :CONSUMER_GROUP_NOT_EMPTY_ERRORS,
        :CONSUMER_GROUP_SUBSCRIBED_ERRORS
      )

      class << self
        # @param group_id [String] group for which we want to move offsets
        # @param topics_with_partitions_and_offsets [Hash] hash with topics and settings
        # @see #seek
        def seek(group_id, topics_with_partitions_and_offsets)
          new.seek(group_id, topics_with_partitions_and_offsets)
        end

        # @param previous_name [String] old group name
        # @param new_name [String] new group name
        # @param topics [Array<String>] topics for which we want to copy offsets
        # @see #copy
        def copy(previous_name, new_name, topics)
          new.copy(previous_name, new_name, topics)
        end

        # @param previous_name [String] old group name
        # @param new_name [String] new group name
        # @param topics [Array<String>] topics for which we want to migrate offsets
        # @param delete_previous [Boolean] should we delete previous group after rename
        # @see #rename
        def rename(previous_name, new_name, topics, delete_previous: true)
          new.rename(previous_name, new_name, topics, delete_previous: delete_previous)
        end

        # @param group_id [String] group name
        # @see #delete
        def delete(group_id)
          new.delete(group_id)
        end

        # @param group_id [String] consumer group id
        # @param topics_with_partitions [Array<String>, Hash{String => Array<Integer>}] topics or
        #   topics with partitions for which we want to delete committed offsets
        # @see #delete_offsets
        def delete_offsets(group_id, topics_with_partitions)
          new.delete_offsets(group_id, topics_with_partitions)
        end

        # @param group_id [String] group id to trigger rebalance for
        # @see #trigger_rebalance
        def trigger_rebalance(group_id)
          new.trigger_rebalance(group_id)
        end

        # @param groups_with_topics [Hash{String => Array<String>}] hash with group names with
        #   array of topics
        # @param active_topics_only [Boolean] if set to false, will select also inactive topics
        # @see #read_lags_with_offsets
        def read_lags_with_offsets(groups_with_topics = {}, active_topics_only: true)
          new.read_lags_with_offsets(
            groups_with_topics,
            active_topics_only: active_topics_only
          )
        end

        # @param group_ids [String, Array<String>] consumer group or groups to read
        # @see #read_committed_offsets
        def read_committed_offsets(*group_ids)
          new.read_committed_offsets(*group_ids)
        end

        # @see #list
        def list
          new.list
        end

        # @param group_ids [String, Array<String>] consumer group or groups to describe
        # @see #describe
        def describe(*group_ids)
          new.describe(*group_ids)
        end

        # @see #isolation_level
        def isolation_level
          new.isolation_level
        end
      end

      # Moves the offset on a given group and provided topic to the requested location
      #
      # @param group_id [String] id of the group for which we want to move the existing offset
      # @param topics_with_partitions_and_offsets [Hash] Hash with list of topics and settings to
      #   where to move given consumer. It allows us to move particular partitions or whole
      #   topics if we want to reset all partitions to for example a point in time.
      #
      # @return [true]
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when the consumer group id or one of
      #   the topic names has a null byte
      #
      # @raise [Karafka::Errors::ConsumerGroupNotEmptyError] when the consumer group has active
      #   members. Kafka accepts offset changes only for consumer groups without members, so this
      #   method should **not** be executed on a running consumer group.
      #
      # @example Move a single topic partition nr 1 offset to 100
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => { 1 => 100 } })
      #
      # @example Move offsets on all partitions of a topic to 100
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => 100 })
      #
      # @example Move offset to 5 seconds ago on partition 2
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => { 2 => 5.seconds.ago } })
      #
      # @example Move to the earliest offset on all the partitions of a topic
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => 'earliest' })
      #
      # @example Move to the latest (high-watermark) offset on all the partitions of a topic
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => 'latest' })
      #
      # @example Move offset of a single partition to earliest
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => { 1 => 'earliest' } })
      #
      # @example Move offset of a single partition to latest
      #   Karafka::Admin::ConsumerGroups.seek('group-id', { 'topic' => { 1 => 'latest' } })
      def seek(group_id, topics_with_partitions_and_offsets)
        validate_group_ids!([group_id])
        validate_topic_names!(topics_with_partitions_and_offsets.keys)

        tpl_base = {}

        # Normalize the data so we always have all partitions and topics in the same format
        # That is in a format where we have topics and all partitions with their per partition
        # assigned offsets
        topics_with_partitions_and_offsets.each do |topic, partitions_with_offsets|
          tpl_base[topic] = {}

          if partitions_with_offsets.is_a?(Hash)
            tpl_base[topic] = partitions_with_offsets
          else
            topic_info = topics_admin.info(topic)
            topic_info[:partition_count].times do |partition|
              tpl_base[topic][partition] = partitions_with_offsets
            end
          end
        end

        tpl_base.transform_values! do |partitions|
          partitions.transform_values do |position|
            # Support both symbol and string based references
            casted_position = position.is_a?(Symbol) ? position.to_s : position

            # This remap allows us to transform some special cases in a reference that can be
            # understood by Kafka
            case casted_position
            # Earliest is not always 0. When compacting/deleting it can be much later, that's why
            # we fetch the oldest possible offset
            # false is treated the same as 'earliest'
            when "earliest", false
              LONG_TIME_AGO
            # Latest will always be the high-watermark offset and we can get it just by getting
            # a future position
            when "latest"
              Time.now + DAY_IN_SECONDS
            # Regular offset case
            else
              position
            end
          end
        end

        tpl = Rdkafka::Consumer::TopicPartitionList.new
        # In case of time based location, we need to to a pre-resolution, that's why we keep it
        # separately
        time_tpl = Rdkafka::Consumer::TopicPartitionList.new

        # Distribute properly the offset type
        tpl_base.each do |topic, partitions_with_offsets|
          partitions_with_offsets.each do |partition, offset|
            target = offset.is_a?(Time) ? time_tpl : tpl
            target.to_h[topic] ||= []
            target.to_h[topic] << Rdkafka::Consumer::Partition.new(partition, offset)
          end
        end

        deduplicate_partitions(tpl, time_tpl)

        # If we have any time based stuff to resolve, we need to do it prior to commits
        resolve_time_based_offsets(time_tpl, tpl) unless time_tpl.empty?

        commit_offsets(group_id, tpl)
      end

      # Takes group and its topics and copies all the offsets to a new named group
      #
      # @param previous_name [String] old group name
      # @param new_name [String] new group name
      # @param topics [Array<String>] topics for which we want to migrate offsets during rename
      #
      # @return [Boolean] true if anything was migrated, otherwise false
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the consumer group ids or
      #   topic names has a null byte
      #
      # @raise [Karafka::Errors::ConsumerGroupNotEmptyError] when the new consumer group has
      #   active members. Kafka accepts offset changes only for consumer groups without members,
      #   so this method should **not** be executed on a running consumer group.
      #
      # @note If new group exists, old offsets will be added to it.
      def copy(previous_name, new_name, topics)
        validate_group_ids!([previous_name, new_name])

        remap = Hash.new { |h, k| h[k] = {} }

        old_lags = read_lags_with_offsets({ previous_name => topics })

        return false if old_lags.empty?
        return false if old_lags.values.all? { |topic_data| topic_data.values.all?(&:empty?) }

        read_lags_with_offsets({ previous_name => topics })
          .fetch(previous_name)
          .each do |topic, partitions|
            partitions.each do |partition_id, details|
              offset = details[:offset]

              # No offset on this partition
              next if offset.negative?

              remap[topic][partition_id] = offset
            end
          end

        seek(new_name, remap)

        true
      end

      # Takes group and its topics and migrates all the offsets to a new named group
      #
      # @param previous_name [String] old group name
      # @param new_name [String] new group name
      # @param topics [Array<String>] topics for which we want to migrate offsets during rename
      # @param delete_previous [Boolean] should we delete previous group after rename.
      #   Defaults to true.
      #
      # @return [Boolean] true if rename (and optionally removal) was ok or false if there was
      #   nothing really to rename
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the consumer group ids or
      #   topic names has a null byte
      #
      # @raise [Karafka::Errors::ConsumerGroupNotEmptyError] when the new consumer group has
      #   active members. Kafka accepts offset changes only for consumer groups without members,
      #   so this method should **not** be executed on a running consumer group.
      # @raise [Karafka::Errors::ConsumerGroupNotEmptyError] when the previous consumer group has
      #   active members. This is checked before any offsets are copied, so nothing is changed in
      #   either of the consumer groups, unless a member joins during the rename.
      #
      # @note After migration unless `delete_previous` is set to `false`, old group will be
      #   removed.
      #
      # @note If new group exists, old offsets will be added to it.
      def rename(previous_name, new_name, topics, delete_previous: true)
        unless describe(previous_name).first[:members].empty?
          raise(Errors::ConsumerGroupNotEmptyError, previous_name)
        end

        copy_result = copy(previous_name, new_name, topics)

        return false unless copy_result
        return copy_result unless delete_previous

        delete(previous_name)

        true
      end

      # Removes given consumer group
      #
      # @param group_id [String] consumer group name
      #
      # @return [void]
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when the consumer group id has a null
      #   byte
      #
      # @raise [Karafka::Errors::ConsumerGroupNotEmptyError] when the consumer group has active
      #   members. Kafka removes only consumer groups without members, so this method should
      #   **not** be executed on a running consumer group.
      # @raise [Rdkafka::RdkafkaError] (`group_id_not_found`) when the consumer group does not
      #   exist.
      def delete(group_id)
        validate_group_ids!([group_id])

        with_admin do |admin|
          handler = admin.delete_group(group_id)
          handler.wait(max_wait_timeout_ms: max_wait_time_ms)
        rescue Rdkafka::RdkafkaError => e
          raise unless CONSUMER_GROUP_NOT_EMPTY_ERRORS.include?(e.code)

          raise(Errors::ConsumerGroupNotEmptyError, group_id)
        end
      end

      # Deletes committed offsets of a consumer group for given topics or topics partitions,
      # leaving the consumer group and its other committed offsets in place
      #
      # @param group_id [String] consumer group id
      # @param topics_with_partitions [Array<String>, Hash{String => Array<Integer>}] names of
      #   topics for which we want to delete offsets on all the partitions or a hash with topics
      #   and partitions for which we want to delete offsets
      #
      # @return [true]
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when the consumer group id or one of
      #   the topic names has a null byte
      #
      # @raise [Karafka::Errors::ConsumerGroupSubscribedToTopicError] when the consumer group has
      #   active members subscribed to any of the topics. Kafka keeps the offsets of those topics,
      #   so offsets of a running consumer are never lost. Its message names the consumer group and
      #   all the rejected partitions (`topic#partition`).
      #
      # @note Kafka handles each topic on its own. When some of the topics are rejected because
      #   the consumer group is subscribed to them, offsets of the other topics from the same
      #   request are already deleted when the error is raised.
      #
      # @note This operation is destructive and irreversible. When the consumer group starts
      #   consuming the topic again, it starts from the `initial_offset`.
      #
      # @example Delete offsets of all the partitions of a topic
      #   Karafka::Admin::ConsumerGroups.delete_offsets('group-id', ['topic'])
      #
      # @example Delete offsets of partitions 0 and 1 of a topic
      #   Karafka::Admin::ConsumerGroups.delete_offsets('group-id', { 'topic' => [0, 1] })
      def delete_offsets(group_id, topics_with_partitions)
        validate_group_ids!([group_id])

        tpl = Rdkafka::Consumer::TopicPartitionList.new

        if topics_with_partitions.is_a?(Hash)
          validate_topic_names!(topics_with_partitions.keys)
          topics_with_partitions.each { |topic, partitions| tpl.add_topic(topic, partitions) }
        else
          validate_topic_names!(topics_with_partitions)
          topics_with_partitions.each do |topic|
            tpl.add_topic(topic, topics_admin.info(topic)[:partition_count])
          end
        end

        return true if tpl.empty?

        with_admin do |admin|
          with_retries(COORDINATOR_NOT_READY_ERRORS) do
            handle = admin.delete_consumer_group_offsets(group_id, tpl)
            # We read the report first, as the error raised by the handle names only the first
            # rejected partition
            report = handle.wait(max_wait_timeout_ms: max_wait_time_ms, raise_response_error: false)

            rejected = (report&.partitions || []).select do |partition|
              CONSUMER_GROUP_SUBSCRIBED_ERRORS.include?(partition[:error]&.code)
            end

            unless rejected.empty?
              raise(
                Errors::ConsumerGroupSubscribedToTopicError,
                "#{group_id}: #{rejected.map { |details| "#{details[:topic]}##{details[:partition]}" }.join(", ")}"
              )
            end

            # Raises any other error of the deletion
            handle.wait(max_wait_timeout_ms: max_wait_time_ms)
          end

          true
        end
      end

      # Triggers a rebalance for the specified group by briefly joining and leaving
      #
      # @param group_id [String] group id to trigger rebalance for
      #
      # @return [void]
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when the group is not found in routing
      #
      # @raise [Karafka::Errors::InvalidConfigurationError] when the group has no topics
      #
      # @note This method creates a temporary "fake" consumer that joins the group,
      #   triggering a rebalance when it joins and another when it leaves. This should only be
      #   used for operational/testing purposes as it causes two rebalances.
      #
      # @note The group does not need to be running for this to work, but if it is,
      #   it will experience rebalances.
      #
      # @note The behavior follows the configured rebalance protocol. For cooperative sticky
      #   rebalancing or KIP-848 based protocols, there may be no immediate reaction to the
      #   rebalance trigger as these protocols allow incremental partition reassignments without
      #   stopping all consumers.
      #
      # @note Topics are always detected from the routing configuration. The consumer settings
      #   (kafka config) are taken from the first topic in the group to ensure
      #   consistency with the actual consumer configuration.
      #
      # @example Trigger rebalance for a group
      #   Karafka::Admin::ConsumerGroups.trigger_rebalance('my-group')
      def trigger_rebalance(group_id)
        # Only consumer groups can be rebalanced via the classic group protocol. Share groups
        # (KIP-932) are not eligible, so they are not considered here
        group = Karafka::App.routes.consumer_groups.find { |g| g.id == group_id }

        unless group
          raise(
            Errors::InvalidArgumentError,
            "Group '#{group_id}' not found in routing"
          )
        end

        topics = group.topics.map(&:name)

        if topics.empty?
          raise(
            Errors::InvalidConfigurationError,
            "Group '#{group_id}' has no topics"
          )
        end

        # Get the first topic to extract kafka settings
        first_topic = group.topics.first

        # Build consumer settings using the group's kafka config from first topic
        # This ensures we use the same settings as the actual consumers
        # Following the same pattern as in Karafka::Connection::ConsumerGroups::Client#build_kafka
        consumer_settings = Setup::AttributesMap.consumer_group(first_topic.kafka.dup)
        consumer_settings[:"group.id"] = group.id
        consumer_settings[:"enable.auto.offset.store"] = false
        consumer_settings[:"auto.offset.reset"] ||= first_topic.initial_offset

        with_consumer(consumer_settings) do |consumer|
          # Subscribe to the topics - this triggers the first rebalance
          consumer.subscribe(*topics)

          # Wait briefly (100ms) to allow the rebalance to initiate
          # The actual rebalance happens asynchronously, so we just need to give it a moment
          sleep(0.1)

          # Unsubscribe - this will trigger the second rebalance when the consumer closes
          # The ensure block in with_consumer will handle the unsubscribe and close for the
          # dedicated consumer created here. This operation subscribes and must never run on
          # an external client as nothing would restore its subscription
        end
      end

      # Reads lags and offsets for given topics in the context of groups defined in the routing
      #
      # @param groups_with_topics [Hash{String => Array<String>}] hash with group names with
      #   array of topics to query per group inside
      # @param active_topics_only [Boolean] if set to false, when we use routing topics, will
      #   select also topics that are marked as inactive in routing
      #
      # @return [Hash{String => Hash{Integer => Hash{Integer => Object}}}] hash where the top
      #   level keys are the groups and values are hashes with topics and inside
      #   partitions with lags and offsets
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the consumer group ids or
      #   topic names has a null byte
      #
      # @note For topics that do not exist, topic details will be set to an empty hash
      #
      # @note For topics that exist but were never consumed by a given group we set `-1` as lag
      #   and the offset on each of the partitions that were not consumed.
      #
      # @note This lag reporting is for committed lags and is "Kafka-centric", meaning that this
      #   represents lags from Kafka perspective and not the consumer. They may differ.
      def read_lags_with_offsets(groups_with_topics = {}, active_topics_only: true)
        validate_group_ids!(groups_with_topics.keys)
        validate_topic_names!(groups_with_topics.values.flatten)

        # We first fetch all the topics with partitions count that exist in the cluster so we
        # do not query for topics that do not exist and so we can get partitions count for all
        # the topics we may need. The non-existent and not consumed will be filled at the end
        existing_topics = cluster_info.topics.to_h do |topic|
          [topic[:topic_name], topic[:partition_count]]
        end.freeze

        # If no expected groups, we use all from routing that have active topics. Share groups
        # (KIP-932) do not store classic committed offsets, so they are not queried here
        if groups_with_topics.empty?
          groups_with_topics = Karafka::App.routes.consumer_groups.to_h do |group|
            group_topics = group.topics.select do |group_topic|
              active_topics_only ? group_topic.active? : true
            end

            [group.id, group_topics.map(&:name)]
          end
        end

        # We make a copy because we will remove once with non-existing topics
        # We keep original requested groups with topics for later backfilling
        queryable_groups = groups_with_topics.dup
        queryable_groups.transform_values!(&:dup)

        # We can query only topics that do exist, this is why we are cleaning those that do not
        # exist
        queryable_groups.each_value do |requested_topics|
          requested_topics.delete_if { |topic| !existing_topics.include?(topic) }
        end

        groups_lags = Hash.new { |h, k| h[k] = {} }
        groups_offs = Hash.new { |h, k| h[k] = {} }

        # Do not query consumer groups whose requested topics do not exist
        queryable_groups.delete_if { |_, topics| topics.empty? }

        read_offsets_and_lags(queryable_groups, existing_topics, groups_offs, groups_lags)

        groups_with_topics.each do |group, topics|
          groups_lags[group]

          topics.each do |topic|
            groups_lags[group][topic] ||= {}

            next unless existing_topics.key?(topic)

            # We backfill because there is a case where our group would consume for
            # example only one partition out of 20, rest needs to get -1
            existing_topics[topic].times do |partition_id|
              groups_lags[group][topic][partition_id] ||= -1
            end
          end
        end

        merged = Hash.new { |h, k| h[k] = {} }

        groups_lags.each do |group, topics|
          topics.each do |topic, partitions|
            merged[group][topic] = {}

            partitions.each do |partition, lag|
              merged[group][topic][partition] = {
                offset: groups_offs.fetch(group).fetch(topic).fetch(partition),
                lag: lag
              }
            end
          end
        end

        merged
      end

      # Reads all committed offsets of given consumer groups without listing topics or partitions
      #
      # @param group_ids [String, Array<String>] id of the consumer group to read or a list of
      #   them
      #
      # @return [Hash{String => Hash{String => Hash{Integer => Integer}}}] committed offsets per
      #   consumer group, topic name and partition, with consumer groups in the order of
      #   `group_ids`
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the consumer group ids has
      #   a null byte
      #
      # @note Only partitions with a committed offset are included, so a consumer group without
      #   any committed offsets (or one that does not exist) maps to an empty hash.
      #
      # @note Kafka fetches committed offsets one consumer group per request, so this sends one
      #   request per consumer group. Each request is independent of the number of topics and
      #   partitions in the cluster.
      #
      # @note Same as consumers, under `read_committed` we fetch only stable committed offsets.
      #
      # @example Read committed offsets of a consumer group
      #   Karafka::Admin::ConsumerGroups.read_committed_offsets('billing')
      #   # => { 'billing' => { 'payments' => { 0 => 120, 1 => 98 } } }
      #
      # @example Read committed offsets of several consumer groups
      #   Karafka::Admin::ConsumerGroups.read_committed_offsets('billing', 'never-consumed')
      #   # => { 'billing' => { 'payments' => { 0 => 120, 1 => 98 } }, 'never-consumed' => {} }
      def read_committed_offsets(*group_ids)
        group_ids = group_ids.flatten.uniq
        validate_group_ids!(group_ids)

        require_stable = isolation_level == IsolationLevels::READ_COMMITTED
        groups_offs = {}

        return groups_offs if group_ids.empty?

        with_admin do |admin|
          group_ids.each do |group_id|
            offsets = groups_offs[group_id] = {}

            report = with_retries(OFFSETS_FETCH_RETRYABLE_ERRORS) do
              admin
                .list_consumer_group_offsets(group_id, require_stable_offsets: require_stable)
                .wait(max_wait_timeout_ms: max_wait_time_ms)
            end

            report.partitions.each do |details|
              offset = details[:offset]

              next unless offset

              (offsets[details[:topic]] ||= {})[details[:partition]] = offset
            end
          end
        end

        groups_offs
      end

      # Lists all consumer groups in the cluster together with their current state.
      #
      # This is a read-only, lightweight introspection call: it answers "which groups exist and
      # what state is each in" without touching offsets or members. Use it to tell an `:empty`
      # group (offsets present, no live members) apart from a `:dead`/absent one.
      #
      # @return [Array<Hash>] one entry per consumer group. Each entry is a hash with:
      #   - `:group_id` [String] the consumer group id, as UTF-8
      #   - `:state` [Symbol] cooked group state, one of `:unknown`, `:preparing_rebalance`,
      #     `:completing_rebalance`, `:stable`, `:dead`, `:empty`
      #
      # @raise [Rdkafka::RdkafkaError] when the listing is partial. `ListConsumerGroups` fans out
      #   to every broker and returns valid groups and per-broker errors separately, so an
      #   unreachable broker yields a partial group list plus an error. We surface that error
      #   rather than returning a silently-incomplete listing, because a dropped broker would make
      #   an existing group look absent to callers relying on presence.
      #
      # @example List all consumer groups with their states
      #   Karafka::Admin::ConsumerGroups.list
      #   # => [
      #   #   { group_id: 'billing', state: :stable },
      #   #   { group_id: 'orders-processor', state: :empty }
      #   # ]
      #
      # @example Check whether a group has live members right now
      #   group = Karafka::Admin.list_consumer_groups.find { |g| g[:group_id] == 'billing' }
      #   group && group[:state] == :stable
      def list
        report = with_admin do |admin|
          admin.list_consumer_groups.wait(max_wait_timeout_ms: max_wait_time_ms)
        end

        raise(report.errors.first) unless report.errors.empty?

        report.groups.map do |group|
          {
            group_id: utf8(group[:group_id]),
            state: CONSUMER_GROUP_STATES.fetch(group[:state], :unknown)
          }
        end
      end

      # Describes consumer groups: their state, type, partition assignor, coordinator and members
      # with their current partition assignments.
      #
      # @param group_ids [String, Array<String>] id of the consumer group to describe or a list of
      #   them. Multiple consumer groups are described in one request.
      #
      # @return [Array<Hash>] consumer group details in the order of `group_ids`, each with:
      #   - `:group_id` [String] the consumer group id
      #   - `:state` [Symbol] consumer group state, one of `:unknown`,
      #     `:preparing_rebalance`, `:completing_rebalance`, `:stable`, `:dead`, `:empty`
      #   - `:type` [Symbol] consumer group protocol type: `:classic`, `:consumer` (KIP-848) or
      #     `:unknown`
      #   - `:partition_assignor` [String, nil] partition assignor in use (e.g. `"range"`)
      #   - `:coordinator` [Hash, nil] the consumer group coordinator broker as
      #     `{ id:, host:, port:, rack: }`
      #   - `:members` [Array<Hash>] current consumer group members, each with `:member_id`,
      #     `:client_id`, `:group_instance_id`, `:host`, `:assignment` (topic name => array of
      #     partitions) and `:target_assignment` (partitions the member is moving to during a
      #     rebalance, in the same format; only KIP-848 consumer groups have it, `nil` otherwise)
      #   All the Strings in it are UTF-8.
      #
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the ids is not a String
      #   with valid UTF-8 bytes or has a null byte. No consumer group is described then.
      # @raise [Rdkafka::RdkafkaError] when any of the consumer groups could not be described
      #
      # @note Even if you request one consumer group, the result is always an array.
      #
      # @note A consumer group id the cluster does not know is not an error. Kafka reports it in
      #   the `:dead` state with no members and librdkafka reports its type as `:classic`, so the
      #   type of a `:dead` consumer group does not tell its real protocol.
      #
      # @note librdkafka does not retry a consumer group coordinator that is not available yet
      #   (e.g. on a fresh cluster), so we retry it for up to `admin.max_retries_duration`.
      #
      # @example Describe a consumer group
      #   Karafka::Admin::ConsumerGroups.describe('billing').first
      #   # => {
      #   #   group_id: 'billing',
      #   #   state: :stable,
      #   #   type: :classic,
      #   #   partition_assignor: 'range',
      #   #   coordinator: { id: 1, host: '127.0.0.1', port: 9092, rack: nil },
      #   #   members: [
      #   #     {
      #   #       member_id: 'rdkafka-959acf9d-9706-46f8-b127-c63861b351dd',
      #   #       client_id: 'rdkafka',
      #   #       group_instance_id: nil,
      #   #       host: '/172.31.0.1',
      #   #       assignment: { 'payments' => [0, 1, 2] },
      #   #       target_assignment: nil
      #   #     }
      #   #   ]
      #   # }
      #
      # @example Describe several consumer groups and print their states
      #   Karafka::Admin::ConsumerGroups.describe('billing', 'orders-processor').each do |group|
      #     puts "#{group[:group_id]}: #{group[:state]} (#{group[:members].size} members)"
      #   end
      def describe(*group_ids)
        group_ids = group_ids.flatten

        return [] if group_ids.empty?

        Contracts::ConsumerGroupIds.new.validate!(
          { group_ids: group_ids, utf8: true },
          Errors::InvalidArgumentError
        )

        start_time = self.class.monotonic_now
        described = {}
        pending = group_ids.uniq(&:b)

        with_admin do |admin|
          until pending.empty?
            report = admin
              .describe_consumer_groups(pending)
              .wait(max_wait_timeout_ms: max_wait_time_ms)

            report.groups.each do |group|
              error = group[:error]

              # librdkafka returns ids as BINARY, so we match them with requested ids by bytes
              unless error
                described[group[:group_id].b] = build_group(group)

                next
              end

              raise(error) unless COORDINATOR_NOT_READY_ERRORS.include?(error.code)
              raise(error) if self.class.monotonic_now - start_time >= self.class.max_retries_duration
            end

            pending = pending.reject { |group_id| described.key?(group_id.b) }

            sleep(self.class.retry_backoff / 1_000.0) unless pending.empty?
          end
        end

        group_ids.map { |group_id| described.fetch(group_id.b) }
      end

      # @return [Integer] isolation level a consumer of this admin instance would use. When not
      #   configured, librdkafka reads committed, so we mirror that default here.
      def isolation_level
        kafka = self.class.app_kafka.merge(self.class.admin_kafka, @custom_kafka)

        case kafka.fetch(:"isolation.level", "read_committed").to_s
        when "read_uncommitted" then IsolationLevels::READ_UNCOMMITTED
        else IsolationLevels::READ_COMMITTED
        end
      end

      private

      # Removes potentially duplicated partition references from each topic partition list in
      # such a way that the newest one stays. Done once per topic and not per each added
      # partition, because re-deduplicating the whole list per partition is O(p^2) per topic.
      #
      # @param tpls [Array<Rdkafka::Consumer::TopicPartitionList>] partition lists to deduplicate
      def deduplicate_partitions(*tpls)
        tpls.each do |tpl|
          tpl.to_h.each_value do |partitions|
            partitions.reverse!
            partitions.uniq!(&:partition)
            partitions.reverse!
          end
        end
      end

      # Resolves time based offsets into real offsets and adds them to the commit tpl
      #
      # @param time_tpl [Rdkafka::Consumer::TopicPartitionList] partitions with `Time` offsets
      # @param tpl [Rdkafka::Consumer::TopicPartitionList] tpl to which resolved offsets go
      def resolve_time_based_offsets(time_tpl, tpl)
        time_specs = time_tpl.to_h.transform_values do |partitions|
          partitions.map do |partition|
            { partition: partition.partition, offset: (partition.offset.to_f * 1_000).to_i }
          end
        end

        with_admin do |admin|
          real_offsets = admin
            .list_offsets(time_specs, isolation_level: isolation_level)
            .wait(max_wait_timeout_ms: max_wait_time_ms)
            .offsets

          # Collect all partitions where the timestamp is beyond the last message
          # (negative offset returned) so we can fetch their HWMs in a single batch
          hwm_specs = {}
          real_offsets.each do |result|
            next unless result[:offset].negative?

            (hwm_specs[result[:topic]] ||= []) << { partition: result[:partition], offset: :latest }
          end

          hwms = {}
          unless hwm_specs.empty?
            admin.list_offsets(hwm_specs).wait(max_wait_timeout_ms: max_wait_time_ms).offsets.each do |r|
              (hwms[r[:topic]] ||= {})[r[:partition]] = r[:offset]
            end
          end

          real_offsets.each do |result|
            name = result[:topic]
            partition = result[:partition]
            # If offset is negative the timestamp was beyond the last message; use HWM
            offset = result[:offset].negative? ? hwms.dig(name, partition) : result[:offset]

            # Since now we have proper offsets, we can add this to the final tpl for commit
            tpl.to_h[name] ||= []
            tpl.to_h[name] << Rdkafka::Consumer::Partition.new(partition, offset)
          end

          deduplicate_partitions(tpl)
        end
      end

      # Commits offsets of a consumer group by altering them from outside of the consumer group
      #
      # @param group_id [String] consumer group id
      # @param tpl [Rdkafka::Consumer::TopicPartitionList] offsets to commit
      #
      # @return [true]
      #
      # @raise [Errors::ConsumerGroupNotEmptyError] when the consumer group has active members
      def commit_offsets(group_id, tpl)
        # We skip partitions without an offset or with a negative one, as Kafka rejects them
        alterable = Rdkafka::Consumer::TopicPartitionList.new

        tpl.to_h.each do |topic, partitions|
          valid = partitions.reject do |partition|
            offset = partition.offset

            offset.nil? || (offset.is_a?(Numeric) && offset.negative?)
          end

          alterable.to_h[topic] = valid unless valid.empty?
        end

        return true if alterable.empty?

        with_admin do |admin|
          with_retries(COORDINATOR_NOT_READY_ERRORS) do
            admin
              .alter_consumer_group_offsets(group_id, alterable)
              .wait(max_wait_timeout_ms: max_wait_time_ms)
          end

          true
        rescue Rdkafka::RdkafkaError => e
          raise unless CONSUMER_GROUP_NOT_EMPTY_ERRORS.include?(e.code)

          raise(Errors::ConsumerGroupNotEmptyError, group_id)
        end
      end

      # Reads committed offsets and lags of each consumer group from outside of it
      #
      # @param groups_with_topics [Hash{String => Array<String>}] consumer groups with existing
      #   topics
      # @param existing_topics [Hash{String => Integer}] existing topics with partition counts
      # @param groups_offs [Hash] committed offsets per consumer group, topic and partition to fill
      # @param groups_lags [Hash] lags per consumer group, topic and partition to fill
      #
      # @note Same as consumers, under `read_committed` we fetch only stable committed offsets
      #   and compute lags against the last stable offset
      def read_offsets_and_lags(groups_with_topics, existing_topics, groups_offs, groups_lags)
        level = isolation_level
        require_stable = level == IsolationLevels::READ_COMMITTED

        with_admin do |admin|
          groups_with_topics.each do |group, topics|
            tpl = Rdkafka::Consumer::TopicPartitionList.new
            topics.each { |topic| tpl.add_topic(topic, existing_topics[topic]) }

            report = with_retries(OFFSETS_FETCH_RETRYABLE_ERRORS) do
              admin
                .list_consumer_group_offsets(
                  group, topic_partition_list: tpl, require_stable_offsets: require_stable
                )
                .wait(max_wait_timeout_ms: max_wait_time_ms)
            end

            latest_specs = {}

            report.partitions.each do |details|
              topic = details[:topic]
              partition = details[:partition]
              offset = details[:offset]

              # -1 when no offset is stored
              (groups_offs[group][topic] ||= {})[partition] = offset || -1
              groups_lags[group][topic] ||= {}

              next unless offset

              (latest_specs[topic] ||= []) << { partition: partition, offset: :latest }
            end

            next if latest_specs.empty?

            admin
              .list_offsets(latest_specs, isolation_level: level)
              .wait(max_wait_timeout_ms: max_wait_time_ms)
              .offsets
              .each do |result|
                topic = result[:topic]
                partition = result[:partition]

                groups_lags[group][topic][partition] =
                  result[:offset] - groups_offs[group][topic][partition]
              end
          end
        end
      end

      # Runs the block and retries it on given transient errors for up to
      # `admin.max_retries_duration`
      #
      # @param errors [Array<Symbol>] codes of `Rdkafka::RdkafkaError` to retry on
      # @return [Object] result of the block
      def with_retries(errors)
        start_time = self.class.monotonic_now

        begin
          yield
        rescue Rdkafka::RdkafkaError => e
          raise unless errors.include?(e.code)
          raise if self.class.monotonic_now - start_time >= self.class.max_retries_duration

          sleep(self.class.retry_backoff / 1_000.0)

          retry
        end
      end

      # @param group [Hash] consumer group description from `DescribeConsumerGroupsReport`
      # @return [Hash] consumer group description with the state and type as symbols
      def build_group(group)
        coordinator = group[:coordinator]

        {
          group_id: utf8(group[:group_id]),
          state: CONSUMER_GROUP_STATES.fetch(group[:state], :unknown),
          type: CONSUMER_GROUP_TYPES.fetch(group[:type], :unknown),
          partition_assignor: utf8(group[:partition_assignor]),
          coordinator: coordinator && coordinator.merge(
            host: utf8(coordinator[:host]),
            rack: utf8(coordinator[:rack])
          ),
          members: group[:members].map { |member| build_member(member) }
        }
      end

      # @param member [Hash] consumer group member from `DescribeConsumerGroupsReport`
      # @return [Hash] consumer group member with UTF-8 strings
      def build_member(member)
        target_assignment = member[:target_assignment]

        {
          member_id: utf8(member[:member_id]),
          client_id: utf8(member[:client_id]),
          group_instance_id: utf8(member[:group_instance_id]),
          host: utf8(member[:host]),
          assignment: member[:assignment].transform_keys { |topic_name| utf8(topic_name) },
          target_assignment: target_assignment&.transform_keys { |topic_name| utf8(topic_name) }
        }
      end

      # @param string [String, nil] string read from librdkafka, which is BINARY
      # @return [String, nil] UTF-8 copy of the string or nil when there is none
      def utf8(string)
        string && String.new(string, encoding: Encoding::UTF_8)
      end

      # @param group_ids [Array<String>] consumer group ids to validate
      # @raise [Karafka::Errors::InvalidArgumentError] when any of the ids has a null byte
      def validate_group_ids!(group_ids)
        Contracts::ConsumerGroupIds.new.validate!(
          { group_ids: group_ids },
          Errors::InvalidArgumentError
        )
      end
    end
  end
end
