# frozen_string_literal: true

module Karafka
  # Namespace for Kafka connection related logic
  module Connection
    module ConsumerGroups
      # An abstraction layer on top of the rdkafka consumer.
      #
      # One thread, the listener, polls and closes it. Workers may call `#pause`, `#seek`,
      # `#store_offset`, `#commit_offsets` and `#assignment_lost?` from their own threads. It also
      # provides some security measures so we won't end up operating on a closed consumer instance
      # as it causes Ruby VM process to crash.
      class Client
        include Karafka::Core::Helpers::Time
        include Helpers::ConfigImporter.new(
          logger: %i[logger],
          tick_interval: %i[internal tick_interval],
          shutdown_timeout: %i[shutdown_timeout],
          batch_polling: %i[internal connection batch_polling]
        )

        attr_reader :rebalance_manager

        # @return [Karafka::Routing::SubscriptionGroup] subscription group to which this client
        #   belongs to
        attr_reader :subscription_group

        # @return [String] underlying consumer name
        # @note Consumer name may change in case we regenerate it
        attr_reader :name

        # @return [String] id of the client
        attr_reader :id

        # @return [Karafka::Connection::Proxy, nil] proxy wrapping the underlying rdkafka consumer
        #   instance or nil when the connection was not yet established. Used by the admin APIs
        #   external client support to run admin operations on top of a running consumer
        #   connection. Low-level internal API.
        attr_reader :wrapped_kafka

        # How many times should we retry polling in case of a failure
        MAX_POLL_RETRIES = 20

        # How much time of the total shutdown time can we wait for our manual unsubscribe before
        # attempting to close without unsubscribe. We try to wait for 50% of the shutdown time
        # before we move to a regular unsubscribe.
        COOP_UNSUBSCRIBE_FACTOR = 0.5

        private_constant :MAX_POLL_RETRIES, :COOP_UNSUBSCRIBE_FACTOR

        # Creates a new consumer instance.
        #
        # @param subscription_group [Karafka::Routing::SubscriptionGroup] subscription group
        #   with all the configuration details needed for us to create a client
        # @param batch_poll_breaker [Proc] proc that when evaluated to false will cause the batch
        #   poll loop to finish early. This improves the shutdown and dynamic multiplication as it
        #   allows us to early break on long polls.
        # @return [Karafka::Connection::ConsumerGroups::Client]
        def initialize(subscription_group, batch_poll_breaker)
          @id = SecureRandom.hex(6)
          # Name is set when we build consumer
          @name = ""
          @closed = false
          @subscription_group = subscription_group
          @buffer = RawMessagesBuffer.new
          @offset_regression_tracker = OffsetRegressionTracker.new
          @drain_seek_planner = DrainSeekPlanner.new
          @batch_polling = batch_polling
          @rebalance_manager = Rebalancing::Manager.new(@subscription_group.id)
          @rebalance_buffer_cleaner = Rebalancing::BufferCleaner.new(@subscription_group, @buffer)

          @poll_error_classifier = PollErrorClassifier.new(
            auto_create_topics: Karafka::Core::Helpers::Kafka::Config.enabled?(
              @subscription_group.kafka[:"allow.auto.create.topics"]
            )
          )
          # The rebalance callback runs the internal handlers directly, before it publishes the
          # rebalance events, so a user subscriber that raises cannot skip them.
          @rebalance_callback = Instrumentation::Callbacks::ConsumerGroups::Rebalance.new(
            @subscription_group,
            id,
            [@rebalance_manager, @rebalance_buffer_cleaner]
          )
          @offset_commit_callback = Instrumentation::Callbacks::ConsumerGroups::OffsetCommit.new(
            @subscription_group,
            id
          )
          @mode = Mode.new

          @interval_runner = Helpers::IntervalRunner.new do
            events_poll
            # events poller returns nil when not running often enough, hence we don't use the
            # boolean to be explicit
            batch_poll_breaker.call ? :run : :stop
          end

          # There are few operations that can happen in parallel from the listener threads as well
          # as from the workers. They are not fully thread-safe because they may be composed out of
          # few calls to Kafka or out of few internal state changes. That is why we mutex them.
          # It mostly revolves around pausing and resuming.
          @mutex = Mutex.new
          # We need to keep track of what we have paused for resuming
          # In case we loose partition, we still need to resume it, otherwise it won't be fetched
          # again if we get reassigned to it later on. We need to keep them as after revocation we
          # no longer may be able to fetch them from Kafka. We could build them but it is easier
          # to just keep them here and use if needed when cannot be obtained
          @paused_tpls = Hash.new { |h, k| h[k] = {} }
          # Partitions sought by `#seek` or `#pause` with an offset since the last drain call
          @sought_partitions = Hash.new { |h, k| h[k] = {} }
          # Set when a batch ended on an assignment before any message arrived. The next batch then
          # ends on its first message, as it does when the message arrives in the assignment poll
          @end_on_first_message = false
        end

        # Fetches messages within boundaries defined by the settings (time, size, topics, etc).
        #
        # Also periodically runs the events polling to trigger events callbacks.
        #
        # @return [Karafka::Connection::MessagesBuffer] messages buffer that holds messages per
        #   topic partition
        # @note This method should not be executed from many threads at the same time
        def batch_poll
          time_poll = TimeTrackers::Poll.new(@subscription_group.max_wait_time)

          @buffer.clear
          @rebalance_manager.clear

          events_poll

          max_messages = @subscription_group.max_messages

          end_on_first_message = @end_on_first_message
          @end_on_first_message = false

          loop do
            eofed = false

            time_poll.start

            # Don't fetch more messages if we do not have any time left
            break if time_poll.exceeded?
            # Don't fetch more messages if we've fetched max that we've wanted
            break if @buffer.size >= max_messages

            # Fetch message within our time boundaries
            response = poll(time_poll.remaining)

            # We track when last polling happened so we can provide means to detect upcoming
            # `max.poll.interval.ms` limit
            @buffer.polled

            case response
            when :tick_time
              nil
            # We get a hash only in case of eof error
            when Hash
              @buffer.eof(response[:topic], response[:partition])

              # Eof events of other partitions are often ready as well, so they land in this batch
              drain(max_messages - @buffer.size, time_poll) if drain?(end_on_first_message)
            when nil
              nil
            else
              @buffer << response
              @offset_regression_tracker.store(response)

              # After a rebalance in this poll, the batch ends below without draining, so the drain
              # clean-up never removes messages of partitions assigned back in that rebalance
              eofed = drain(max_messages - @buffer.size, time_poll) if drain?(end_on_first_message)
            end

            # Upon polling rebalance manager might have been updated.
            # If partition revocation happens, we need to remove messages from revoked partitions
            # as well as ensure we do not have duplicated due to the offset reset for partitions
            # that we got assigned
            #
            # We also do early break, so the information about rebalance is used as soon as possible
            if @rebalance_manager.changed?
              # A partition assigned back later starts from its committed offset, which can be
              # behind what we handed over before. That is not a regression, so we do not compare
              # with offsets from before the revocation
              @offset_regression_tracker.forget(@rebalance_manager.revoked_partitions)

              # Since rebalances do not occur often, we can run events polling as well without
              # any throttling
              events_poll

              @end_on_first_message = @buffer.size.zero? && !@rebalance_manager.assigned_partitions.empty?

              break
            end

            # Do not wait for a full batch when the assignment came without messages
            break if end_on_first_message && @buffer.size.positive?

            # If we were signaled from the outside to break the loop, we should
            break if @interval_runner.call == :stop

            # Track time spent on all of the processing and polling
            time_poll.checkpoint

            # Finally once we've (potentially) removed revoked, etc, if no messages were returned
            # and it was not an early poll exist, we can break. We also break if we got the eof
            # signaling to propagate it asap
            # Worth keeping in mind, that the rebalance manager might have been updated despite no
            # messages being returned during a poll
            break if response.nil? || response.is_a?(Hash) || eofed
          end

          @buffer
        end

        # Stores offset for a given partition of a given topic based on the provided message.
        #
        # @param message [Karafka::Messages::Message]
        # @param offset_metadata [String, nil] offset storage metadata or nil if none
        def store_offset(message, offset_metadata = nil)
          internal_store_offset(message, offset_metadata)
        end

        # @return [Boolean] true if our current assignment has been lost involuntarily.
        def assignment_lost?
          kafka.assignment_lost?
        end

        # @return [Rdkafka::Consumer::TopicPartitionList] current active assignment
        def assignment
          kafka.assignment
        end

        # Commits the offset on a current consumer in a non-blocking or blocking way.
        #
        # @param async [Boolean] should the commit happen async or sync (async by default)
        # @return [Boolean] did committing was successful. It may be not, when we no longer own
        #   given partition.
        #
        # @note This will commit all the offsets for the whole consumer. In order to achieve
        #   granular control over where the offset should be for particular topic partitions, the
        #   store_offset should be used to only store new offset when we want them to be flushed
        #
        # @note This method for async may return `true` despite involuntary partition revocation as
        #   it does **not** resolve to `lost_assignment?`. It returns only the commit state
        #   operation result.
        def commit_offsets(async: true)
          internal_commit_offsets(async: async)
        end

        # Commits offset in a synchronous way.
        #
        # @see `#commit_offset` for more details
        def commit_offsets!
          commit_offsets(async: false)
        end

        # Seek to a particular message. The next poll on the topic/partition will return the
        # message at the given offset.
        #
        # @param message [Messages::Message, Messages::Seek] message to which we want to seek to.
        #   It can have the time based offset.
        # @note Please note, that if you are seeking to a time offset, getting the offset is
        #   blocking
        def seek(message)
          @mutex.synchronize do
            @sought_partitions[message.topic][message.partition] = true
            internal_seek(message)
          end
        end

        # Pauses given partition and moves back to last successful offset processed.
        #
        # @param topic_name [String] topic name
        # @param partition [Integer] partition
        # @param offset [Integer, nil] offset of the message on which we want to pause (this message
        #   will be reprocessed after getting back to processing) or nil if we want to pause and
        #   resume from the consecutive offset (+1 from the last message passed to us by librdkafka)
        # @param timeout [Integer] number of ms timeout of pause. It is used only for
        #   instrumentation and not in the pause itself as pausing on this level is infinite always.
        # @note This will pause indefinitely and requires manual `#resume`
        # @note When `#internal_seek` is not involved (when offset is `nil`) we will not purge the
        #   librdkafka buffers and continue from the last cursor offset
        # @note We accept the timeout value on this layer to have a cohesive pause/resume
        #   instrumentation, where all the details are available. It is especially needed, when
        def pause(topic_name, partition, offset = nil, timeout = 0)
          @mutex.synchronize do
            # Do not pause if the client got closed, would not change anything
            return if @closed

            internal_commit_offsets(async: true)

            # Here we do not use our cached tpls because we should not try to pause something we do
            # not own anymore.
            tpl = topic_partition_list(topic_name, partition)

            return unless tpl

            Karafka.monitor.instrument(
              "client.pause",
              caller: self,
              subscription_group: @subscription_group,
              topic: topic_name,
              partition: partition,
              offset: offset,
              timeout: timeout
            )

            @paused_tpls[topic_name][partition] = tpl

            kafka.pause(tpl)

            # If offset is not provided, will pause where it finished.
            # This makes librdkafka not purge buffers and can provide significant network savings
            # when we just want to pause before further processing without changing the offsets
            return unless offset

            pause_msg = Messages::Seek.new(topic_name, partition, offset)

            @sought_partitions[topic_name][partition] = true

            internal_seek(pause_msg)
          end
        end

        # Resumes processing of a give topic partition after it was paused.
        #
        # @param topic_name [String] topic name
        # @param partition [Integer] partition
        def resume(topic_name, partition)
          @mutex.synchronize do
            return if @closed

            # We now commit offsets on rebalances, thus we can do it async just to make sure
            internal_commit_offsets(async: true)

            # If we were not able, let's try to reuse the one we have (if we have)
            tpl = topic_partition_list(topic_name, partition) || @paused_tpls[topic_name][partition]

            return unless tpl

            # If we did not have it, it means we never paused this partition, thus no resume should
            # happen in the first place
            return unless @paused_tpls[topic_name].delete(partition)

            Karafka.monitor.instrument(
              "client.resume",
              caller: self,
              subscription_group: @subscription_group,
              topic: topic_name,
              partition: partition
            )

            kafka.resume(tpl)
          end
        end

        # Gracefully stops topic consumption.
        def stop
          # librdkafka has several constant issues when shutting down during rebalance. This is
          # an issue that gets back every few versions of librdkafka in a limited scope, for example
          # for cooperative-sticky or in a general scope. This is why we unsubscribe and wait until
          # we no longer have any assignments. That way librdkafka consumer shutdown should never
          # happen with rebalance associated with the given consumer instance. Since we do not want
          # to wait forever, we also impose a limit on how long should we wait. This prioritizes
          # shutdown stability over endless wait.
          #
          # The `@unsubscribing` ensures that when there would be a direct close attempt, it
          # won't get into this loop again. This can happen when supervision decides it should close
          # things faster
          #
          # See https://github.com/confluentinc/librdkafka/issues/4792
          # See https://github.com/confluentinc/librdkafka/issues/4527
          if unsubscribe?
            @unsubscribing = true

            # Give 50% of time for the final close before we reach the forceful
            max_wait = shutdown_timeout * COOP_UNSUBSCRIBE_FACTOR
            used = 0
            stopped_at = monotonic_now

            unsubscribe

            until assignment.empty? && left_group?
              used += monotonic_now - stopped_at
              stopped_at = monotonic_now

              break if used >= max_wait

              sleep(0.1)

              ping
            end
          end

          close
        end

        # Marks given message as consumed.
        #
        # @param message [Karafka::Messages::Message] message that we want to mark as processed
        # @param metadata [String, nil] offset storage metadata or nil if none
        # @return [Boolean] true if successful. False if we no longer own given partition
        # @note This method won't trigger automatic offsets commits, rather relying on the offset
        #   check-pointing trigger that happens with each batch processed. It will however check the
        #   `librdkafka` assignment ownership to increase accuracy for involuntary revocations.
        def mark_as_consumed(message, metadata = nil)
          store_offset(message, metadata) && !assignment_lost?
        end

        # Marks a given message as consumed and commits the offsets in a blocking way.
        #
        # @param message [Karafka::Messages::Message] message that we want to mark as processed
        # @param metadata [String, nil] offset storage metadata or nil if none
        # @return [Boolean] true if successful. False if we no longer own given partition
        def mark_as_consumed!(message, metadata = nil)
          return false unless mark_as_consumed(message, metadata)

          commit_offsets!
        end

        # Closes and resets the client completely.
        def reset
          Karafka.monitor.instrument(
            "client.reset",
            caller: self,
            subscription_group: @subscription_group
          ) do
            close

            @interval_runner.reset
            @closed = false
            @unsubscribing = false
            @paused_tpls.clear
            @end_on_first_message = false
          end
        end

        # Runs a single poll on the main queue and consumer queue ignoring all the potential errors
        # This is used as a keep-alive in the shutdown stage and any errors that happen here are
        # irrelevant from the shutdown process perspective
        #
        # This is used only to trigger rebalance callbacks and other callbacks
        def ping
          events_poll(100)
          poll(100)
        rescue Rdkafka::RdkafkaError
          nil
        end

        # Triggers the rdkafka main queue events by consuming this queue. This is not the consumer
        # consumption queue but the one with:
        #   - error callbacks
        #   - stats callbacks
        #   - OAUTHBEARER token refresh callbacks
        #
        # @param timeout [Integer] number of milliseconds to wait on events or 0 not to wait.
        # @param safe [Boolean] when true, rescues Rdkafka::RdkafkaError so callers in
        #   shutdown/quiet paths do not trigger a full listener reset. When shutting down, errors
        #   at this layer are not relevant enough. We want to log them but we should not propagate
        #   them any further.
        #
        # @note It is non-blocking when timeout 0 and will not wait if queue empty. It costs up to
        #   2ms when no callbacks are triggered.
        def events_poll(timeout = 0, safe: false)
          kafka.events_poll(timeout)

          # Emit event for monitoring - happens once per tick_interval (default 5s)
          # Listeners can check assignment_lost?, track polling health, etc.
          Karafka.monitor.instrument(
            "client.events_poll",
            caller: self,
            subscription_group: @subscription_group
          )
        rescue Rdkafka::RdkafkaError
          safe ? nil : raise
        end

        # Returns pointer to the consumer group metadata. It is used only in the context of
        # exactly-once-semantics in transactions, this is why it is never remapped to Ruby
        # @return [FFI::Pointer]
        def consumer_group_metadata_pointer
          kafka.consumer_group_metadata_pointer
        end

        # Return the current committed offset per partition for this consumer group.
        # The offset field of each requested partition will either be set to stored offset or to
        # -1001 in case there was no stored offset for that partition.
        #
        # @param tpl [Rdkafka::Consumer::TopicPartitionList] for which we want to get committed
        # @return [Rdkafka::Consumer::TopicPartitionList]
        # @raise [Rdkafka::RdkafkaError] When getting the committed positions fails.
        # @note It is recommended to use this only on rebalances to get positions with metadata
        #   when working with metadata as this is synchronous
        def committed(tpl = nil)
          @wrapped_kafka.committed(tpl)
        end

        # Reads watermark offsets for given topic
        #
        # @param topic_name [String] topic name
        # @param partition [Integer] partition number
        # @return [Array<Integer, Integer>] watermark offsets (low, high)
        def query_watermark_offsets(topic_name, partition)
          @wrapped_kafka.query_watermark_offsets(topic_name, partition)
        end

        # Resolves offsets of many partitions with one batched request instead of one broker
        # roundtrip per partition.
        #
        # @param topic_partition_offsets [Hash{String => Array<Hash>}] topics with arrays of
        #   partition offset specs, each with a `:partition` and an `:offset` (`:earliest`,
        #   `:latest`, `:max_timestamp` or an integer timestamp in ms)
        # @return [Array<Hash>] resolved offsets, each with `:topic`, `:partition` and `:offset`
        # @note This consumer own isolation level is forwarded to the query and, as of
        #   karafka-rdkafka 0.30.0, honoured by the underlying batched `ListOffsets`, so for a
        #   read_committed consumer `:latest` resolves to the last stable offset - matching the
        #   consumer `query_watermark_offsets`. On a topic with an in-flight transaction `:latest`
        #   therefore excludes the uncommitted messages a read_committed consumer will not see.
        #   Non-transactional topics are unaffected (LSO == HWM).
        def read_partition_offsets(topic_partition_offsets)
          @wrapped_kafka.read_partition_offsets(
            topic_partition_offsets,
            isolation_level: isolation_level
          )
        end

        # @return [String] safe inspection string that is causing circular dependencies and other
        #   issues
        def inspect
          state = @closed ? "closed" : "open"
          "#<#{self.class.name} id=#{@id.inspect} name=#{@name.inspect} state=#{state}>"
        end

        private

        # @return [Integer] isolation level of this consumer mapped to the constant expected by the
        #   offsets queries. It cannot change after the client is created, hence memoized.
        # @note When not configured, librdkafka reads committed, so we mirror that default here.
        def isolation_level
          @isolation_level ||=
            case @subscription_group.kafka.fetch(:"isolation.level", "read_committed").to_s
            when "read_uncommitted" then Admin::IsolationLevels::READ_UNCOMMITTED
            else Admin::IsolationLevels::READ_COMMITTED
            end
        end

        # When we cannot store an offset, it means we no longer own the partition
        #
        # Non thread-safe offset storing method
        # @param message [Karafka::Messages::Message]
        # @param metadata [String, nil] offset storage metadata or nil if none
        # @return [Boolean] true if we could store the offset (if we still own the partition)
        def internal_store_offset(message, metadata)
          @wrapped_kafka.store_offset(message, metadata)
        end

        # Non thread-safe message committing method
        # @param async [Boolean] should the commit happen async or sync (async by default)
        # @return [Boolean] true if offset commit worked, false if we've lost the assignment
        # @note We do **not** consider `no_offset` as any problem and we allow to commit offsets
        #   even when no stored, because with sync commit, it refreshes the ownership state of the
        #   consumer in a sync way.
        def internal_commit_offsets(async: true)
          @wrapped_kafka.commit_offsets(async: async)
        end

        # Non-mutexed seek that should be used only internally. Outside we expose `#seek` that is
        # wrapped with a mutex.
        #
        # @param message [Messages::Message, Messages::Seek] message to which we want to seek to.
        #   It can have the time based offset.
        #
        # @note Will not invoke seeking if the desired seek would lead us to the current position.
        #   This prevents us from flushing librdkafka buffer when it is not needed.
        def internal_seek(message)
          # If the seek message offset is in a time format, we need to find the closest "real"
          # offset matching before we seek
          if message.offset.is_a?(Time)
            tpl = Rdkafka::Consumer::TopicPartitionList.new
            tpl.add_topic_and_partitions_with_offsets(
              message.topic,
              message.partition => message.offset
            )

            # Now we can overwrite the seek message offset with our resolved offset and we can
            # then seek to the appropriate message
            # We set the timeout to 2_000 to make sure that remote clusters handle this well
            real_offsets = @wrapped_kafka.offsets_for_times(tpl)
            # We always ask for one partition, so result will contain array with only one element
            # that is the partition we were interested it regardless its number
            detected_partition = real_offsets.to_h.dig(message.topic, 0)

            # There always needs to be an offset. In case we seek into the future, where there
            # are no offsets yet, we get -1 which indicates the most recent offset
            # We should always detect offset, whether it is 0, -1 or a corresponding
            message.offset = detected_partition&.offset || raise(Errors::InvalidTimeBasedOffsetError)
          end

          # Those two are librdkafka hardcoded values
          message.offset = -1 if message.offset.to_s == "latest"
          message.offset = -2 if message.offset.to_s == "earliest"

          # Never seek if we would get the same location as we would get without seeking
          # This prevents us from the expensive buffer purges that can lead to increased network
          # traffic and can cost a lot of money
          #
          # This code adds around 0.01 ms per seek but saves from many user unexpected behaviours in
          # seeking and pausing
          position = topic_partition_position(message.topic, message.partition)

          # Always seek if current position cannot be fetched or is negative. Offset seek can also
          # be negative (-1 or -2) and we should not compare it with the position because they are
          # special (earliest or latest)
          return kafka.seek(message) if position.negative?
          # If offset is the same as the next position, we don't have to seek to get there, hence
          # only in such case we can do nothing.
          return kafka.seek(message) if message.offset != position

          nil
        end

        # Commits the stored offsets in a sync way and closes the consumer.
        def close
          # Once client is closed, we should not close it again
          # This could only happen in case of a race-condition when forceful shutdown happens
          # and triggers this from a different thread
          return if @closed

          @closed = true

          return unless @kafka

          sg_id = @subscription_group.id

          # Remove callbacks runners that were registered
          Karafka::Core::Instrumentation.statistics_callbacks.delete(sg_id)
          Karafka::Core::Instrumentation.oauthbearer_token_refresh_callbacks.delete(sg_id)

          begin
            kafka.close
          ensure
            # Removed only after the close, so errors reported while closing (e.g. a failed close)
            # still reach this subscription group
            Karafka::Core::Instrumentation.error_callbacks.delete(sg_id)
          end

          @kafka = nil
          @wrapped_kafka = nil
          @buffer.clear
          # A new consumer starts from the committed offsets, which can be behind what this one
          # handed over
          @offset_regression_tracker.clear
          # We do not clear rebalance manager here as we may still have revocation info here that we
          # want to consider valid prior to running another reconnection
        end

        # Unsubscribes from all the subscriptions
        # @note This is a private API to be used only on shutdown
        # @note We do not re-raise since this is supposed to be only used on close and can be safely
        #   ignored. We do however want to instrument on it
        def unsubscribe
          kafka.unsubscribe
        rescue Rdkafka::RdkafkaError => e
          Karafka.monitor.instrument(
            "error.occurred",
            caller: self,
            error: e,
            type: "connection.client.unsubscribe.error"
          )
        end

        # @param topic_name [String]
        # @param partition [Integer]
        # @return [Rdkafka::Consumer::TopicPartitionList]
        def topic_partition_list(topic_name, partition)
          rdkafka_partition = kafka
            .assignment
            .to_h[topic_name]
            &.detect { |part| part.partition == partition }

          return unless rdkafka_partition

          Rdkafka::Consumer::TopicPartitionList.new({ topic_name => [rdkafka_partition] })
        end

        # @param topic_name [String]
        # @param partition [Integer]
        # @return [Integer] current position within topic partition or `-1` if it could not be
        #   established. It may be `-1` in case we lost the assignment or we did not yet fetch data
        #   for this topic partition
        def topic_partition_position(topic_name, partition)
          rd_partition = Rdkafka::Consumer::Partition.new(partition, nil, 0)
          tpl = Rdkafka::Consumer::TopicPartitionList.new(topic_name => [rd_partition])

          kafka.position(tpl).to_h.fetch(topic_name).first.offset || -1
        end

        # Performs a single poll operation and handles retries and errors
        #
        # Keep in mind, that this timeout will be limited by a tick interval value, because we
        # cannot block on a single poll longer than that. Otherwise our events polling would not
        # be able to run frequently enough. This means, that even if you provide big value, it
        # will not block for that long. This is anyhow compensated by the `#batch_poll` that can
        # run for extended period of time but will run events polling frequently while waiting
        # for the requested total time.
        #
        # @param timeout [Integer] timeout for a single poll.
        # @return [Rdkafka::Consumer::Message, nil, Symbol] fetched message, nil if nothing polled
        #   within the time we had or symbol indicating the early return reason
        def poll(timeout)
          time_poll ||= TimeTrackers::Poll.new(timeout)

          return nil if time_poll.exceeded?

          time_poll.start
          remaining = time_poll.remaining

          # We should not run a single poll longer than the tick frequency. Otherwise during a single
          # `#batch_poll` we would not be able to run `#events_poll` often enough effectively
          # blocking events from being handled.
          poll_tick = [timeout, tick_interval].min

          result = kafka.poll(poll_tick)

          # If we've got a message, we can return it
          return result if result

          time_poll.checkpoint

          # We need to check if we have used all the allocated time as depending on the outcome, the
          # batch loop behavior will differ. Using all time means, that we had nothing to do as no
          # messages were present but if we did not exceed total time, it means we can still try
          # polling again as we are withing user expected max wait time
          used = remaining - time_poll.remaining

          # In case we did not use enough time, it means that an internal event occured that means
          # that something has changed without messages being published. For example a rebalance.
          # In cases like this we finish early as well
          return nil if used < poll_tick

          # If we did not exceed total time allocated, it means that we finished because of the
          # tick interval time limitations and not because time run out without any data
          time_poll.exceeded? ? nil : :tick_time
        rescue Rdkafka::RdkafkaError => e
          decision = @poll_error_classifier.call(e, app_running: Karafka::App.running?)

          case decision.action
          when :return_details
            return e.details
          when :topics_unknown
            instrument_topics_unknown(e)

            return nil
          end

          retryable = decision.action == :retry &&
            time_poll.attempts <= MAX_POLL_RETRIES &&
            time_poll.retryable?

          instrument_poll_error(e) if decision.report || !retryable

          raise unless retryable

          time_poll.checkpoint
          time_poll.backoff

          # poll may not only return message but also can run callbacks and if they changed,
          # despite the errors we need to delegate to the other app parts
          @rebalance_manager.changed? ? nil : retry
        end

        # A batch that ends on its first message does not drain, as a batch whose assignment poll
        # returned a message does not either
        #
        # @param end_on_first_message [Boolean] does this batch end on its first message
        # @return [Boolean] should we drain after the blocking poll
        def drain?(end_on_first_message)
          @batch_polling && !end_on_first_message && !@rebalance_manager.changed?
        end

        # Takes, in one non-blocking call, the messages librdkafka has already fetched, so we do not
        # cross into it once per message. It only follows a blocking `#poll` and never replaces it:
        # the blocking poll is what waits for data, owns the time budget of the batch and retries
        # with a backoff, while the drain only takes what is already there. Every item is handled
        # in order, because the ones after an error are already dequeued.
        #
        # @param room [Integer] how many messages we can still take into the buffer
        # @param time_poll [Karafka::TimeTrackers::Poll] time tracker of the batch
        # @return [Boolean] true if any of the partitions is still at eof after the drain
        def drain(room, time_poll)
          return false unless room.positive?
          return false unless clear_sought_partitions

          eofed = false
          retryable = nil

          kafka.poll_batch_nb(0, max_items: room).each do |item|
            unless item.is_a?(Rdkafka::RdkafkaError)
              @offset_regression_tracker.track(item)

              next @buffer << item
            end

            # Eofs are frequent and need neither the error handling nor the time check below
            if item.code == :partition_eof
              @buffer.eof(item.details[:topic], item.details[:partition])
              eofed = true

              next
            end

            # A drain neither waits nor retries, so an error is judged by the time tracker as on the
            # first attempt of a blocking `#poll`, with the time the batch has left after the
            # blocking poll before it. The tracker allows a first attempt regardless of the time
            # left, but we still ask it, so the drain follows its retry policy if that changes. An
            # error that keeps coming behind messages is seen only by drains, so it never gets a
            # backoff. The time left does not change during the drain, so it is checked once
            if retryable.nil?
              attempt = TimeTrackers::Poll.new(time_poll.remaining - time_poll.elapsed)
              attempt.start
              retryable = attempt.retryable?
            end

            decision = @poll_error_classifier.call(item, app_running: Karafka::App.running?)

            case decision.action
            when :topics_unknown
              instrument_topics_unknown(item)
            when :retry
              instrument_poll_error(item) if decision.report || !retryable

              raise item unless retryable
            when :raise
              instrument_poll_error(item)

              raise item
            else
              raise Karafka::Errors::UnsupportedCaseError, decision.action
            end
          end

          # Revocation callbacks run inside of the drain call, before its messages reach the buffer.
          # The drain runs only without an earlier rebalance in this batch, so all the revocations
          # are from the drain itself. An eager assign that librdkafka serves without a revoke is
          # published with one (`Callbacks::ConsumerGroups::Rebalance`), so it is handled as any
          # other. Only when the assignments tracker forgot the previous assignment as lost there is
          # no revoke, and no clean-up is needed: librdkafka drops what the drain took before the
          # assign (`rd_kafka_purge_outdated_messages`, rdkafka_queue.c)
          if @rebalance_manager.changed?
            rewinds = @drain_seek_planner.rewinds(
              @buffer,
              @rebalance_manager.revoked_partitions,
              @rebalance_manager.reassigned_partitions
            )
            eofs = reassigned_eofs

            @rebalance_buffer_cleaner.remove_revoked_and_duplicated_messages(
              @rebalance_manager.revoked_partitions
            )

            eofs.each { |topic, partition| @buffer.eof(topic, partition) }
          end

          rewound = @offset_regression_tracker.rewound
          alignments = @drain_seek_planner.alignments(@buffer, rewound) if rewound

          seek_after_drain(rewinds, alignments) if rewinds || alignments

          # A message after an eof of the same partition clears its eof
          eofed && @buffer.eof?
        end

        # Finds partitions revoked and assigned back within the drain that returned only an eof. We
        # drop everything the drain took for them, but librdkafka reports an eof once per fetch
        # start, so without new messages there would be no other one. With messages we do not need
        # it, because we seek back to them and get the eof again.
        #
        # @return [Array<Array(String, Integer)>] topics and partitions to have the eof kept
        def reassigned_eofs
          eofs = []

          @buffer.each do |topic, partition, messages, eof|
            next unless eof && messages.empty?
            next unless @rebalance_manager.reassigned_partitions[topic]&.include?(partition)

            eofs << [topic, partition]
          end

          eofs
        end

        # Forgets the partitions sought before the drain, so only the seeks newer than what it takes
        # win over the seeks it plans.
        #
        # A worker can hold the mutex for many seconds, e.g. when it seeks to a `Time` and brokers
        # are slow. We do not wait for it before the drain call, so polling can go on meanwhile. We
        # cannot clear without the mutex either, because that would drop the record of the seek in
        # progress and the drain could overwrite it. So we do not drain and the batch goes on with
        # blocking polls. Only a drain that planned seeks waits, see `#seek_after_drain`.
        #
        # @return [Boolean] false when another thread is seeking, pausing or resuming right now
        def clear_sought_partitions
          return false unless @mutex.try_lock

          begin
            @sought_partitions.each_value(&:clear)
          ensure
            @mutex.unlock
          end

          true
        end

        # Seeks partitions after a drain, only in the two cases where taking many messages in one
        # call leaves librdkafka in a different place than one blocking poll per message would.
        # With one message per poll we never had to seek, and in steady state we still do not: with
        # ascending offsets and no rebalance inside of the drain, both lists are empty.
        #
        # Rewinds: a blocking poll that serves a rebalance ends the batch, so it never returns
        # messages from both sides of a re-assignment. A drain serves the rebalance callbacks in the
        # middle of its call, so it can return messages of one partition from both before its
        # revocation and after its re-assignment. We cannot tell them apart and drop them all, as we
        # do for any revoked partition, but the ones from after the re-assignment were already taken
        # from librdkafka and would be lost. We go back to the lowest of them, and only when
        # librdkafka is already past it, so a partition is never moved forward. It needs both
        # callbacks within one non-blocking call, so it is rare, but it does not need anything to be
        # broken.
        #
        # Alignments: a blocking poll sets the position of a partition to its message, while a
        # drain moves it only forward. When offsets go back without a seek (e.g. a recreated
        # topic), the position stays ahead of what we handed over. A pause without an offset
        # resumes from the position and we skip seeks to the position, so both would skip
        # messages. An ordinary seek back (e.g. a retry) is also planned here, but the position is
        # then already right and `#internal_seek` does nothing. On a transactional topic it can be
        # one past the last message because of a marker, and we then seek once and fetch again
        # what was prefetched. No message is lost.
        #
        # A partition sought by `#seek` or `#pause` with an offset after the drain call is skipped:
        # that seek is newer than our plan and wins.
        #
        # This waits for a seek or pause that another thread started during the drain call, also of
        # another partition. We cannot skip it, because the planned seeks have to run before the
        # next poll. Without them messages would be lost.
        #
        # @param rewinds [Array<Messages::Seek>, nil] seeks back to the lowest drained offsets
        # @param alignments [Array<Messages::Seek>, nil] seeks to right after the last drained
        #   messages
        def seek_after_drain(rewinds, alignments)
          @mutex.synchronize do
            rewinds&.each do |rewind|
              next if sought?(rewind)

              position = topic_partition_position(rewind.topic, rewind.partition)

              internal_seek(rewind) if position > rewind.offset
            end

            alignments&.each do |alignment|
              next if sought?(alignment)

              internal_seek(alignment)
            end
          end
        end

        # @param seek [Messages::Seek] seek planned after a drain
        # @return [Boolean] was its partition sought by `#seek` or `#pause` since the drain call
        def sought?(seek)
          partitions = @sought_partitions.fetch(seek.topic, nil)

          partitions ? partitions.key?(seek.partition) : false
        end

        # @param error [Rdkafka::RdkafkaError] unknown topic error from polling
        def instrument_topics_unknown(error)
          Karafka.monitor.instrument(
            "client.topics.unknown",
            caller: self,
            subscription_group: @subscription_group,
            topic: error.details[:topic],
            error: error
          )
        end

        # @param error [Rdkafka::RdkafkaError] error from polling
        def instrument_poll_error(error)
          Karafka.monitor.instrument(
            "error.occurred",
            caller: self,
            error: error,
            type: "connection.client.poll.error"
          )
        end

        # Builds a new rdkafka consumer instance based on the subscription group configuration
        # @return [Rdkafka::Consumer]
        def build_consumer
          Rdkafka::Config.logger = logger

          # We need to refresh the setup of this subscription group in case we started running in a
          # swarm. The initial configuration for validation comes from the parent node, but it needs
          # to be altered in case of a static group membership usage for correct mapping of the
          # group instance id.
          @subscription_group.refresh

          config = Rdkafka::Config.new(@subscription_group.kafka)
          config.consumer_rebalance_listener = @rebalance_callback
          config.consumer_offset_commit_listener = @offset_commit_callback
          # We want to manage the events queue independently from the messages queue. Thanks to that
          # we can ensure, that we get statistics and errors often enough even when not polling
          # new messages. This allows us to report statistics while data is still being processed
          config.consumer_poll_set = false

          # Do not start native kafka so we can inject the oauth bearer callbacks if needed
          consumer = config.consumer(native_kafka_auto_start: false)
          @name = consumer.name

          # Register statistics runner for this particular type of callbacks
          Karafka::Core::Instrumentation.statistics_callbacks.add(
            @subscription_group.id,
            Instrumentation::Callbacks::ConsumerGroups::Statistics.new(
              @subscription_group.id,
              @subscription_group.group.id,
              @name
            )
          )

          # Register error tracking callback
          Karafka::Core::Instrumentation.error_callbacks.add(
            @subscription_group.id,
            Instrumentation::Callbacks::ConsumerGroups::Error.new(
              @subscription_group.id,
              @subscription_group.group.id,
              @name
            )
          )

          Karafka::Core::Instrumentation.oauthbearer_token_refresh_callbacks.add(
            @subscription_group.id,
            Instrumentation::Callbacks::OauthbearerTokenRefresh.new(
              consumer
            )
          )

          # Subscription needs to happen after we assigned the rebalance callbacks just in case of
          # a race condition
          subscriptions = @subscription_group.subscriptions
          assignments = @subscription_group.assignments(consumer)

          if subscriptions
            consumer.subscribe(*subscriptions)
            @mode.subscribe!
          elsif assignments
            consumer.assign(assignments)
            @mode.assign!
          end

          consumer
        rescue
          # If anything past the consumer allocation raises (e.g., subscribe/assign failing due to
          # DNS, unknown_topic_or_part, unreleased_instance_id for static group membership,
          # transient broker issues, etc.), we must clean up the native rdkafka handle and the
          # callback registry entries we just added. Otherwise the oauth callback keeps a strong
          # reference to the consumer, pinning it from GC, and the native rd_kafka_t plus its
          # internal pipe FDs and housekeeping threads leak. Callers up the stack (the listener
          # rescue + reset loop) will simply retry build_consumer.
          sg_id = @subscription_group.id
          Karafka::Core::Instrumentation.statistics_callbacks.delete(sg_id)
          Karafka::Core::Instrumentation.error_callbacks.delete(sg_id)
          Karafka::Core::Instrumentation.oauthbearer_token_refresh_callbacks.delete(sg_id)

          # Close safely if the consumer was allocated. Native kafka was never started
          # (native_kafka_auto_start: false and we did not reach @kafka.start), so close only
          # destroys the inner handle without needing to join any polling thread.
          begin
            consumer&.close
          rescue
            nil
          end

          raise
        end

        # @return [Rdkafka::Consumer] librdkafka consumer instance
        def kafka
          return @kafka if @kafka

          @kafka = build_consumer
          @wrapped_kafka = Proxy.new(@kafka)
          # We start it only after everything is configured so oauth or any other early-run client
          # related operations can occur. Otherwise, if all kafka referencing setup would not be
          # done, we could not intercept the invocations to kafka via client methods.
          @kafka.start
          @kafka
        end

        # @return [Boolean] true when this member is no longer in the group. The assignment is
        #   empty while the revoke-time offset commit is still in flight, and the classic protocol
        #   sends the `LeaveGroup` only after that commit. A close in between drops the leave and
        #   the other members wait for `session.timeout.ms`. librdkafka clears the member id when
        #   it sends the `LeaveGroup`, so we wait for that.
        # @note The KIP-848 consumer protocol keeps its client-generated member id after the
        #   leave, and librdkafka leaves on close there, so we do not wait for it.
        def left_group?
          return true if @subscription_group.kafka[:"group.protocol"].to_s.casecmp?("consumer")

          kafka.member_id.to_s.empty?
        end

        # Decides whether or not we should unsubscribe prior to closing.
        #
        # We cannot do it when there is a static group membership assignment as it would be
        # reassigned. We cannot do it also for assign mode because then there are no subscriptions
        # We also do not do it if there are no assignments at all as it does not make sense. A
        # client without a consumer (never started or already reset) has no assignments and we do
        # not want to build a consumer only to check that
        #
        # @return [Boolean] should we unsubscribe prior to shutdown
        def unsubscribe?
          return false unless @kafka
          return false if @unsubscribing
          return false if @subscription_group.kafka.key?(:"group.instance.id")
          return false unless @mode.subscribe?
          return false if assignment.empty?

          true
        end
      end
    end
  end
end
