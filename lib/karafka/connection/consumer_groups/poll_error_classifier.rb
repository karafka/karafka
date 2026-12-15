# frozen_string_literal: true

module Karafka
  module Connection
    module ConsumerGroups
      # Decides how the client should react to an error raised by librdkafka when polling.
      #
      # It only classifies the error. Running the decision (instrumentation, backoff, retry budget
      # and the retry itself) stays in the client, as `retry` has to be called from within the
      # `rescue` block it belongs to. All the state it depends on is passed in, so the same error
      # with the same state always gets the same decision.
      class PollErrorClassifier
        # Decision about a poll error
        #
        # @!attribute [r] action
        #   @return [Symbol] what the client should do:
        #     - `:return_details` - return the error details (end of partition)
        #     - `:topics_unknown` - report the topic as unknown and return nil
        #     - `:retry` - retry the poll when the retry budget allows it, raise otherwise
        #     - `:raise` - raise the error without retrying
        # @!attribute [r] report
        #   @return [Boolean] should the error be reported via `error.occurred` even when it is
        #     retried. Errors that are raised are always reported.
        Decision = Struct.new(:action, :report, keyword_init: true)

        # Errors upon which we early report that something is off without retrying prior to the
        # report. Aside from those we ALWAYS early report and raise on any fatal error.
        EARLY_REPORT_ERRORS = [
          :inconsistent_group_protocol, # 23
          :max_poll_exceeded, # -147
          :network_exception, # 13
          :transport, # -195
          :topic_authorization_failed, # 29
          :group_authorization_failed, # 30
          :cluster_authorization_failed, # 31
          :illegal_generation,
          # this will not recover as fencing is permanent
          :auto_offset_reset, # -140
          # This can happen with new rebalance protocol and same group.instance.id in use
          :unreleased_instance_id # 111
        ].freeze

        # Return the error details without reporting
        RETURN_DETAILS = Decision.new(action: :return_details, report: false).freeze
        # Report the topic as unknown and return nil
        TOPICS_UNKNOWN = Decision.new(action: :topics_unknown, report: false).freeze
        # Report and raise without retrying
        RAISE = Decision.new(action: :raise, report: true).freeze
        # Retry silently
        RETRY = Decision.new(action: :retry, report: false).freeze
        # Report and retry
        REPORT_AND_RETRY = Decision.new(action: :retry, report: true).freeze

        private_constant(
          :EARLY_REPORT_ERRORS,
          :RETURN_DETAILS,
          :TOPICS_UNKNOWN,
          :RAISE,
          :RETRY,
          :REPORT_AND_RETRY
        )

        # @param auto_create_topics [Boolean] is `allow.auto.create.topics` enabled. It does not
        #   change during the subscription group lifetime, so we resolve it only once.
        def initialize(auto_create_topics:)
          @auto_create_topics = auto_create_topics
        end

        # @param error [Rdkafka::RdkafkaError] error raised when polling
        # @param app_running [Boolean] is the app still running
        # @return [Decision] what the client should do with the error
        def call(error, app_running:)
          code = error.code

          # If we detect the end of partition which can happen if `enable.partition.eof` is set to
          # true, we can just return fast. This will fast yield whatever set of messages we
          # already have instead of waiting. This can be used for better latency control when we
          # do not expect a lof of lag and want to quickly move to processing.
          # We can also pass the eof notion to the consumers for improved decision making.
          return RETURN_DETAILS if code == :partition_eof

          # See
          # https://github.com/confluentinc/confluent-kafka-dotnet/issues/1366#issuecomment-821842990
          # librdkafka reports subscribed topics that do not exist. With auto creation allowed they
          # may still be created, so we only report it and wait
          return TOPICS_UNKNOWN if code == :unknown_topic_or_part && @auto_create_topics

          # Any fatal error leaves the librdkafka handle unusable, so we never retry it and let the
          # listener reset the client instead
          return RAISE if error.fatal?
          # No sense in retrying when no topic/partition and we're no longer running
          return RAISE if code == :unknown_topic_or_part && !app_running

          # There are retryable issues on which we want to report fast as they are source of
          # problems and can mean some bigger system instabilities
          # Those are mainly network issues and exceeding the max poll interval
          # We want to report early on max poll interval exceeding because it may mean that the
          # underlying processing is taking too much time and it is not LRJ
          return REPORT_AND_RETRY if EARLY_REPORT_ERRORS.include?(code)
          return REPORT_AND_RETRY if code == :unknown_topic_or_part
          # Partition errors may skip their message on retry, so we report them
          return REPORT_AND_RETRY if error.details.key?(:offset)

          # Most of the errors can be safely ignored as librdkafka will recover from them
          # See https://github.com/edenhill/librdkafka/issues/1987#issuecomment-422008750
          # See https://github.com/edenhill/librdkafka/wiki/Error-handling
          RETRY
        end
      end
    end
  end
end
