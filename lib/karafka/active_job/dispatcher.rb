# frozen_string_literal: true

module Karafka
  module ActiveJob
    # Dispatcher that sends the ActiveJob job to a proper topic based on the queue name
    class Dispatcher
      include Helpers::ConfigImporter.new(
        deserializer: %i[internal active_job deserializer]
      )

      # Defaults for dispatching. They can be updated by using `#karafka_options` on the job
      DEFAULTS = {
        dispatch_method: :produce_async,
        dispatch_many_method: :produce_many_async
      }.freeze

      private_constant :DEFAULTS

      # Builds a dispatcher that reports an unsupported delayed retry once per job class
      def initialize
        @mutex = Mutex.new
        @delayed_retry_job_classes = Set.new
      end

      # @param job [ActiveJob::Base] job
      def dispatch(job)
        Karafka.producer.public_send(
          fetch_option(job, :dispatch_method, DEFAULTS),
          topic: job.queue_name,
          payload: serialize_job(job)
        )
      end

      # Bulk dispatches multiple jobs using the Rails 7.1+ API
      # @param jobs [Array<ActiveJob::Base>] jobs we want to dispatch
      def dispatch_many(jobs)
        # Group jobs by their desired dispatch method
        # It can be configured per job class, so we need to make sure we divide them
        dispatches = Hash.new { |hash, key| hash[key] = [] }

        jobs.each do |job|
          d_method = fetch_option(job, :dispatch_many_method, DEFAULTS)

          dispatches[d_method] << {
            topic: job.queue_name,
            payload: serialize_job(job)
          }
        end

        dispatches.each do |type, messages|
          Karafka.producer.public_send(
            type,
            messages
          )
        end
      end

      # Dispatches jobs due at the current time or in the past. Future jobs need Karafka Pro
      # Scheduled Messages, so they are not dispatched. Past and present are supported for things
      # like continuation and `#retry_on` API with no wait and no jitter.
      #
      # @param job [Object] job we want to enqueue
      # @param timestamp [Time] time when job should run
      #
      # @raise [Exception] the job's own error when it is a Rails retry (e.g. `#retry_on` with a
      #   wait) of the job a Karafka consumer is executing. Karafka then retries the job with its
      #   pause and backoff.
      # @raise [NotImplementedError] for any other future job, including ActiveJob Continuation
      #   resumes
      #
      # @note For ActiveJob Continuation to work without Pro, configure your continuable jobs:
      #   self.resume_options = { wait: 0 }
      #
      # @note For `#retry_on` to work without Pro, configure with:
      #   retry_on SomeError, wait: 0, jitter: 0
      def dispatch_at(job, timestamp)
        # Dispatch at is used by some of the ActiveJob features that actually do not back-off
        # but things go via this API nonetheless.
        if timestamp.to_f <= Time.now.to_f
          dispatch(job)
        elsif delayed_retry?(job)
          error = $!

          notify_delayed_retry_unsupported(job, error)

          raise error
        else
          raise NotImplementedError, <<~ERROR_MESSAGE
            Scheduling jobs in the future requires Karafka Pro with Scheduled Messages.

            If you're using ActiveJob Continuation, configure your jobs with:
              self.resume_options = { wait: 0 }

            If you're using retry_on, configure with:
              retry_on SomeError, wait: 0, jitter: 0
          ERROR_MESSAGE
        end
      end

      private

      # @param job [ActiveJob::Base] job scheduled in the future
      # @return [Boolean] is it a Rails retry of the job a consumer is executing, made while the
      #   job's error is being handled
      def delayed_retry?(job)
        return false unless $!
        return false unless job.job_id == Thread.current[Consumer::EXECUTED_JOB_ID_KEY]

        !continuation_resume?(job)
      end

      # Continuation resumes go through the same `#retry_job` but they are fixed with
      # `resume_options`, not with `#retry_on`, so they keep the `NotImplementedError` guidance
      #
      # @param job [ActiveJob::Base] job scheduled in the future
      # @return [Boolean] is it an ActiveJob Continuation resume (Rails 8.1+)
      def continuation_resume?(job)
        return false unless defined?(::ActiveJob::Continuable)
        return false unless job.is_a?(::ActiveJob::Continuable)
        return true if $!.is_a?(::ActiveJob::Continuation::Interrupt)

        job.resume_errors_after_advancing? && job.continuation.advanced?
      end

      # Instruments the first delayed retry of each job class, so it is reported once and not on
      # every retry
      #
      # @param job [ActiveJob::Base] job that Rails wanted to retry later
      # @param error [Exception] error of the job
      def notify_delayed_retry_unsupported(job, error)
        first = @mutex.synchronize { @delayed_retry_job_classes.add?(job.class) }

        return unless first

        Karafka.monitor.instrument(
          "active_job.delayed_retry.unsupported",
          caller: self,
          job: job,
          error: error
        )
      end

      # Serializes a job using the configured deserializer
      # This method serves as an extension point and can be wrapped by modules like
      # CurrentAttributes::Persistence
      #
      # @param job [ActiveJob::Base, CurrentAttributes::Persistence::JobWrapper] job to serialize.
      #   When CurrentAttributes are used, this may be a JobWrapper instead of the original job.
      # @return [String] serialized job payload
      def serialize_job(job)
        deserializer.serialize(job)
      end

      # @param job [ActiveJob::Base] job
      # @param key [Symbol] key we want to fetch
      # @param defaults [Hash]
      # @return [Object] options we are interested in
      def fetch_option(job, key, defaults)
        job
          .class
          .karafka_options
          .fetch(key, defaults.fetch(key))
      end
    end
  end
end
