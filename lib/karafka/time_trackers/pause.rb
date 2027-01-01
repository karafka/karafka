# frozen_string_literal: true

module Karafka
  module TimeTrackers
    # Handles Kafka topic partition pausing and resuming with exponential back-offs.
    # Since expiring and pausing can happen from both consumer and listener, this needs to be
    # thread-safe.
    #
    # @note We do not have to worry about performance implications of a mutex wrapping most of the
    #   code here, as this is not a frequently used tracker. It is active only once per batch in
    #   case of long-running-jobs and upon errors.
    class Pause < Base
      attr_reader :attempt, :current_timeout, :started_at

      # @param timeout [Integer] how long should we wait when anything went wrong (in ms)
      # @param max_timeout [Integer, nil] if exponential is on, what is the max value we can reach
      #   exponentially on which we will stay
      # @param exponential_backoff [Boolean] should we wait exponentially or with the same
      #   timeout value
      # @return [Karafka::TimeTrackers::Pause]
      # @example
      #   options = { timeout: 1000, max_timeout: 1000, exponential_backoff: false }
      #   pause = Karafka::TimeTrackers::Pause.new(**options)
      #   pause.expired? #=> true
      #   pause.paused? #=> false
      #   pause.pause
      #   pause.increment
      #   sleep(1.1)
      #   pause.paused? #=> true
      #   pause.expired? #=> true
      #   pause.attempt #=> 1
      #   pause.pause
      #   pause.increment
      #   pause.attempt #=> 2
      #   pause.paused? #=> true
      #   pause.expired? #=> false
      #   pause.resume
      #   pause.attempt #=> 2
      #   pause.paused? #=> false
      #   pause.reset
      #   pause.attempt #=> 0
      def initialize(timeout:, max_timeout:, exponential_backoff:)
        @started_at = nil
        @attempt = 0
        @timeout = timeout
        @current_timeout = timeout
        @max_timeout = max_timeout
        @exponential_backoff = exponential_backoff
        @mutex = Mutex.new
        super()
      end

      # Pauses the processing from now till the end of the interval (backoff or non-backoff)
      # and records the attempt.
      # @param timeout [Integer] timeout value in milliseconds that overwrites the default timeout
      # @note Providing this value can be useful when we explicitly want to pause for a certain
      #   period of time, outside of any regular pausing logic
      def pause(timeout = backoff_interval)
        @mutex.synchronize do
          @current_timeout = timeout
          @started_at = monotonic_now
          @ends_at = @started_at + timeout
        end
      end

      # Marks the pause as started without an end, so it does not expire until the next `#pause`
      # sets its timeout
      def hold
        @mutex.synchronize do
          @started_at = monotonic_now
          @ends_at = Float::INFINITY
        end
      end

      # Increments the number of attempt by 1
      def increment
        @mutex.synchronize do
          @attempt += 1
        end
      end

      # Marks the pause as resumed.
      def resume
        @mutex.synchronize do
          @started_at = nil
          @ends_at = nil
        end
      end

      # Resumes an expired pause and yields while still holding the lock
      #
      # @note A pause started from another thread waits until the block ends. Otherwise its client
      #   pause could land before the client resume done in the block and be undone by it.
      # @note The block must not use this tracker, because the lock is not reentrant
      def resume_expired
        @mutex.synchronize do
          return unless @started_at
          return if @ends_at && monotonic_now < @ends_at

          @started_at = nil
          @ends_at = nil

          yield
        end
      end

      # Resumes only the pause that started at the given time and yields while still holding the lock
      #
      # @param started_at [Float, nil] start time of the pause that we want to resume
      # @note The notes of `#resume_expired` apply here as well
      def resume_started_at(started_at)
        @mutex.synchronize do
          return unless @started_at
          return unless @started_at == started_at

          @started_at = nil
          @ends_at = nil

          yield
        end
      end

      # Expires the pause, so it can be considered expired
      def expire
        @mutex.synchronize do
          @ends_at = nil
        end
      end

      # @return [Boolean] are we paused from processing
      def paused?
        @mutex.synchronize do
          !@started_at.nil?
        end
      end

      # @return [Boolean] did the pause expire
      def expired?
        @mutex.synchronize do
          @ends_at ? monotonic_now >= @ends_at : true
        end
      end

      # Resets the pause attempt count.
      def reset
        @mutex.synchronize do
          @attempt = 0
        end
      end

      # Computes the exponential backoff
      # @return [Integer] backoff in milliseconds
      def backoff_interval
        backoff_factor = @exponential_backoff ? 2**@attempt : 1

        timeout = backoff_factor * @timeout

        (@max_timeout && timeout > @max_timeout) ? @max_timeout : timeout
      end
    end
  end
end
