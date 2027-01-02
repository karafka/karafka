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
        #   target and tombstone are both confirmed. Yielded after each chunk, so the caller can
        #   evict those keys from the daily buffer incrementally.
        # @yieldparam [Array<WaterDrop::Errors::ProduceManyError>] delivery failures this flush
        #   handled instead of raising, reported for each chunk before the next one runs, so a
        #   later chunk raising still leaves the earlier failures observable. The schedules they
        #   concern stay in the daily buffer and are retried on the next tick. Always empty with
        #   a transactional producer.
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

            dispatched, chunk_errors = flush_chunk(chunk)
            yield(dispatched, chunk_errors) unless dispatched.empty? && chunk_errors.empty?

            # A delivery timeout means the broker is unreachable or too slow and each further
            # chunk could block for the full delivery timeout, so stop here. What is left in the
            # buffer stays scheduled; while the timeout keeps repeating, later chunks wait until
            # the broker answers again.
            break if chunk_errors.any? { |error| timed_out?(error) }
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
        # @return [Array(Array<String>, Array<WaterDrop::Errors::ProduceManyError>)] the keys of
        #   the schedules this chunk confirmed dispatched and the failures of its produce calls
        def flush_chunk(chunk)
          errors = []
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
          errors.concat(target_errors)

          # Record before any tombstone goes out: a tombstone may only be produced once its
          # target is confirmed, or a failure between the two calls would lose the schedule
          confirmed.each { |key, offset, _| @delivered[key] = offset }

          ready = tombstones.select { |key, offset, _| @delivered[key] == offset }

          confirmed, tombstone_errors = produce(ready)
          errors.concat(tombstone_errors)

          dispatched = confirmed.map do |key, _, _|
            @delivered.delete(key)
            key
          end

          [dispatched, errors]
        end

        # Produces a batch of messages in a sync way, keeping each message's identity alongside
        # so the caller can tell which entries were confirmed when the batch fails.
        #
        # When the batch fails before a message is dispatched (an inline rejection, like a
        # message for a partition that does not exist), that message is skipped and the ones
        # behind it are produced anyway: the skipped entry stays in the daily buffer and is
        # retried on the next tick, so it cannot starve the rest of the batch.
        #
        # @param entries [Array<Array>] one entry per message: [key, source offset, message]
        # @return [Array(Array, Array<WaterDrop::Errors::ProduceManyError>)] the entries
        #   confirmed delivered and the errors that failed the attempts, empty when all landed
        def produce(entries)
          confirmed = []
          errors = []
          rest = entries

          until rest.empty?
            begin
              config.producer.produce_many_sync(rest.map { |_, _, message| message })
              # A return means every message in the batch reached a final successful delivery
              # report
              confirmed.concat(rest)
              break
            rescue WaterDrop::Errors::ProduceManyError => e
              errors << e

              # `#dispatched` holds the delivery handles in message order: a shorter prefix
              # when the batch failed inline, the full set when a delivery report carried the
              # error. Handles are in final state, except when the wait itself timed out.
              confirmed.concat(
                rest.select.with_index do |_, index|
                  handle = e.dispatched[index]
                  handle && !handle.pending? && handle.create_result.error.nil?
                end
              )

              # The broker is unreachable or too slow: producing the rest now could block for
              # the delivery timeout again, so stop and let the flush decide what to do.
              break if timed_out?(e)

              # An inline rejection stops WaterDrop before the failing message is dispatched,
              # so the handle count is the index of the message that never left. Skip it and
              # try the messages behind it. A failed delivery report means every message was
              # dispatched: those stay for the next tick, there is nothing to retry here.
              rest = (e.dispatched.size < rest.size) ? rest[(e.dispatched.size + 1)..] : []
            end
          end

          [confirmed, errors]
        end

        # Tells whether a failed produce was stopped by a delivery timeout, as opposed to a
        # per-message rejection that does not slow down the following batches.
        #
        # @param error [WaterDrop::Errors::ProduceManyError]
        # @return [Boolean]
        def timed_out?(error)
          cause = error.cause

          return true if cause.is_a?(Rdkafka::AbstractHandle::WaitTimeoutError)

          cause.respond_to?(:code) && cause.code == :msg_timed_out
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
