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
    module ScheduledMessages
      # Dispatcher responsible for dispatching the messages to appropriate target topics and for
      # dispatching other messages. All messages (aside from the once users dispatch with the
      # envelope) are sent via this dispatcher.
      #
      # Messages are buffered and dispatched in batches to improve dispatch performance.
      class Dispatcher
        # @return [Array<Hash>] buffer with message hashes for dispatch
        attr_reader :buffer

        # @param topic_name [String] consumed topic name
        # @param partition [Integer] consumed partition
        def initialize(topic_name, partition)
          @topic = topic_name
          @partition = partition
          @buffer = []
          # Schedules whose target is confirmed delivered but whose tombstone is not confirmed
          # yet, as source key => source offset. Their targets must not be sent again, only the
          # missing tombstone is retried.
          @delivered = {}
          @serializer = Serializer.new
        end

        # Prepares the scheduled message to the dispatch to the target topic. Extracts all the
        # "schedule_" details and prepares it, so the dispatched message goes with the expected
        # attributes to the desired location. Alongside of that it actually builds 2
        # (1 if logs off) messages: tombstone event matching the schedule so it is no longer valid
        # and the log message that has the same data as the dispatched message. Helpful when
        # debugging.
        #
        # @param message [Karafka::Messages::Message] message from the schedules topic.
        #
        # @note This method adds the message to the buffer, does **not** dispatch it.
        # @note It also produces needed tombstone event as well as an audit log message
        def <<(message)
          target_headers = message.raw_headers.merge(
            "schedule_source_topic" => @topic,
            "schedule_source_partition" => @partition.to_s,
            "schedule_source_offset" => message.offset.to_s,
            "schedule_source_key" => message.key
          ).compact

          target = {
            payload: message.raw_payload,
            headers: target_headers
          }

          extract(target, message.headers, :topic)
          extract(target, message.headers, :partition)
          extract(target, message.headers, :key)
          extract(target, message.headers, :partition_key)

          @buffer << target

          # Tombstone message so this schedule is no longer in use and gets removed from Kafka by
          # Kafka itself during compacting. It will not cancel it because already dispatched but
          # will cause it not to be sent again and will be marked as dispatched.
          @buffer << Proxy.tombstone(message: message)
        end

        # Drops the confirmed targets of schedules that stopped waiting for their tombstone.
        # Called once the consumer has loaded its day: a schedule the daily buffer does not
        # hold with the same source offset was cancelled, moved to a later day, skipped after
        # a reload, or its tombstone landed although its delivery report failed. Keeping such
        # entries would grow this dispatcher's memory without a bound on a long assignment.
        #
        # @param buffer [DailyBuffer] daily buffer with the schedules loaded for today
        def evict(buffer)
          @delivered.keep_if { |key, offset| buffer.offset(key).to_s == offset }
        end

        # Builds and dispatches the state report message with schedules details
        #
        # @param tracker [Tracker]
        #
        # @note This is dispatched async because it's just a statistical metric.
        def state(tracker)
          config.producer.produce_async(
            topic: "#{@topic}#{config.states_postfix}",
            payload: @serializer.state(tracker),
            # We use the state as a key, so we always have one state transition data available
            key: "#{tracker.state}_state",
            partition: @partition,
            headers: { "zlib" => "true" }
          )
        end

        # Sends all messages to Kafka in a sync way.
        # We use sync with batches to prevent overloading.
        # When transactional producer in use, this will be wrapped in a transaction automatically.
        #
        # With a non-transactional producer the target and the tombstone of a schedule cannot
        # share a batch: if the target failed while its tombstone landed, the stray tombstone
        # would delete the schedule on the next reload and the message would be lost. Targets go
        # out first and only schedules with a confirmed target get their tombstones produced, so
        # a failed target stays in the daily buffer and is retried until delivered or cancelled.
        #
        # @yieldparam [Array<String>] keys of the schedules confirmed dispatched: the whole chunk
        #   with a transactional producer; with a non-transactional one only the schedules whose
        #   target and tombstone are both confirmed. Yielded as soon as they are known, so the
        #   caller can evict those keys from the daily buffer incrementally.
        # @yieldparam [Array<StandardError>] delivery failures this flush handled instead of
        #   raising, reported before anything else is produced, so a later raise still leaves the
        #   earlier failures observable. The schedules they concern stay in the daily buffer and
        #   are retried on the next tick. Always empty with a transactional producer.
        # @raise [Errors::InvalidFlushError] when called without a block, since a caller that
        #   cannot observe per-chunk confirmations cannot evict incrementally and would
        #   reintroduce the whole-flush-or-nothing duplicate-dispatch window this method exists
        #   to close
        def flush
          unless block_given?
            raise Errors::InvalidFlushError, "#flush requires a block to report per-chunk confirmations"
          end

          until @buffer.empty?
            batch_size = config.flush_batch_size

            # A message's target and its tombstone are always buffered as an adjacent pair (see
            # `#<<`). Rounding the chunk size up to even guarantees a chunk boundary can never
            # fall between them. With an odd (or 1) `flush_batch_size` a transactional chunk
            # could otherwise commit a target without its tombstone, and a later chunk failing
            # would then leave that schedule non-tombstoned in Kafka, to be re-dispatched after
            # a restart/reload. The non-transactional path needs it too: `#flush_chunk` pairs
            # each target with its tombstone via `each_slice(2)`, which only holds while chunks
            # start on a pair boundary.
            batch_size += 1 if batch_size.odd?

            chunk = @buffer.shift(batch_size)

            if config.producer.transactional?
              config.producer.produce_many_sync(chunk)

              yield(chunk.each_slice(2).map { |_, tombstone| tombstone[:key] }, [])

              next
            end

            errors = flush_chunk(chunk) { |keys, failures| yield(keys, failures) }

            # A delivery timeout means the broker is unreachable or too slow and each further
            # chunk could block for the full delivery timeout, so stop here. What is left in the
            # buffer stays scheduled; while the timeout keeps repeating, later chunks wait until
            # the broker answers again.
            break if errors.any? { |error| timed_out?(error) }
          end
        ensure
          # Whether flush finished normally (buffer already empty here, so this is a no-op) or
          # raised partway through, drop anything left. Those messages are still in the daily
          # buffer (their keys were never yielded, so never evicted) and will be re-buffered on
          # the next tick, so stale leftovers here must not be dispatched a second time.
          @buffer.clear
        end

        private

        # Dispatches one chunk with a non-transactional producer: first the targets that are not
        # confirmed delivered yet, then the tombstones of the chunk's schedules whose targets
        # are confirmed. A schedule is confirmed only when both halves landed, so a failure on
        # either half leaves it in the daily buffer for the next tick.
        #
        # @param chunk [Array<Hash>] alternating target and tombstone message hashes
        # @yieldparam [Array<String>] keys of the schedules confirmed dispatched
        # @yieldparam [Array<StandardError>] failures of the produce calls
        # @return [Array<StandardError>] all the failures of this chunk
        def flush_chunk(chunk)
          targets = []
          tombstones = []

          chunk.each_slice(2) do |target, tombstone|
            key = tombstone[:key]
            offset = tombstone[:headers]["schedule_source_offset"]

            # A target confirmed by an earlier flush of this process must not be sent again,
            # only its missing tombstone is retried. A newer schedule re-using the key carries
            # a different source offset and is sent.
            targets << [key, offset, target] unless @delivered[key] == offset

            tombstones << [key, offset, tombstone]
          end

          confirmed, target_errors = produce(targets)

          # Record before any tombstone goes out: a tombstone may only be produced once its
          # target is confirmed, or a failure between the two calls would lose the schedule
          confirmed.each { |key, offset, _| @delivered[key] = offset }

          yield([], target_errors) unless target_errors.empty?

          ready = tombstones.select { |key, offset, _| @delivered[key] == offset }

          confirmed, tombstone_errors = produce(ready)

          dispatched = confirmed.map do |key, _, _|
            @delivered.delete(key)
            key
          end

          yield(dispatched, tombstone_errors) unless dispatched.empty? && tombstone_errors.empty?

          target_errors + tombstone_errors
        end

        # Produces a batch of messages in a sync way, keeping each message's identity alongside
        # so the caller can tell which entries were confirmed when the batch fails.
        #
        # When WaterDrop rejects a message before dispatching it (like one for a partition that
        # does not exist), it also skips all the messages behind it. Those are produced anyway,
        # so a schedule that can never be delivered does not starve the others.
        #
        # @param entries [Array<Array>] one entry per message: [key, source offset, message]
        # @return [Array(Array<Array>, Array<StandardError>)] the entries confirmed delivered and
        #   the failures
        def produce(entries)
          return [[], []] if entries.empty?

          config.producer.produce_many_sync(entries.map(&:last))

          [entries, []]
        rescue WaterDrop::Errors::ProduceManyError => e
          # `#dispatched` holds the delivery handles in message order and ends before the message
          # that was rejected. Handles are in final state, unless the wait itself timed out.
          confirmed = entries.zip(e.dispatched).filter_map do |entry, handle|
            entry if handle && !handle.pending? && handle.create_result.error.nil?
          end

          return [confirmed, [e]] if timed_out?(e)

          skipped_confirmed, skipped_errors = produce_skipped(entries.drop(e.dispatched.size + 1))

          [confirmed + skipped_confirmed, [e, *skipped_errors]]
        end

        # Produces the messages WaterDrop skipped because of a rejected one. They are dispatched
        # one by one and awaited together: repeating the batch would cost a full wait for each
        # further rejected message.
        #
        # @param entries [Array<Array>] one entry per message: [key, source offset, message]
        # @return [Array(Array<Array>, Array<StandardError>)] the entries confirmed delivered and
        #   the failures
        def produce_skipped(entries)
          producer = config.producer
          confirmed = []
          errors = []
          handles = []

          entries.each do |entry|
            handles << [entry, producer.produce_async(entry.last)]
          rescue => e
            # Any error is collected, as raising would lose track of the messages already in flight
            errors << e

            break if timed_out?(e)
          end

          wait_timeout = producer.config.max_wait_timeout

          handles.each do |entry, handle|
            handle.wait(max_wait_timeout_ms: wait_timeout)
            confirmed << entry
          rescue Rdkafka::AbstractHandle::WaitTimeoutError => e
            errors << e
            # The other messages had the same time to be delivered, so do not wait for them again
            wait_timeout = 0
          rescue Rdkafka::RdkafkaError => e
            errors << e
          end

          [confirmed, errors]
        end

        # Tells whether a failure means that the broker is unreachable or too slow, as opposed to
        # a per-message rejection that does not slow down the following messages.
        #
        # @param error [StandardError]
        # @return [Boolean]
        def timed_out?(error)
          [error, error.cause].any? do |failure|
            next true if failure.is_a?(Rdkafka::AbstractHandle::WaitTimeoutError)

            # WaterDrop waits for space in a full queue before it gives up
            failure.is_a?(Rdkafka::RdkafkaError) && %i[msg_timed_out queue_full].include?(failure.code)
          end
        end

        # @return [Karafka::Core::Configurable::Node] scheduled messages config node
        def config
          @config ||= Karafka::App.config.scheduled_messages
        end

        # Extracts and copies the future attribute to a proper place in the target message.
        #
        # @param target [Hash]
        # @param headers [Hash]
        # @param attribute [Symbol]
        def extract(target, headers, attribute)
          schedule_attribute = "schedule_target_#{attribute}"

          return unless headers.key?(schedule_attribute)

          target[attribute] = headers[schedule_attribute]
        end
      end
    end
  end
end
