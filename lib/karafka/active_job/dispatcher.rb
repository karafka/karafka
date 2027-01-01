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

      # @param job [ActiveJob::Base] job
      def dispatch(job)
        Karafka.producer.public_send(
          fetch_option(job, :dispatch_method, DEFAULTS),
          topic: job.queue_name,
          payload: serialize_job(job)
        )
      end

      # Bulk dispatches multiple jobs using the Rails 7.1+ API
      #
      # @param jobs [Array<ActiveJob::Base>] jobs we want to dispatch
      #
      # @note A job scheduled for the future is refused the same way `#dispatch_at` refuses it,
      #   before any message of the batch is sent
      def dispatch_many(jobs)
        # Group jobs by their desired dispatch method
        # It can be configured per job class, so we need to make sure we divide them
        dispatches = Hash.new { |hash, key| hash[key] = [] }

        jobs.each do |job|
          scheduled_at = job.scheduled_at

          raise_unsupported_scheduling if scheduled_at && future?(scheduled_at)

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

      # Raises info, that Karafka backend does not support scheduling jobs if someone wants to
      # schedule jobs in the future. It works for past and present because we want to support
      # things like continuation and `#retry_on` API with no wait and no jitter.
      #
      # @param job [Object] job we cannot enqueue
      # @param timestamp [Time] time when job should run
      #
      # @note Karafka Pro supports future jobs via the Scheduled Messages feature
      #
      # @note When scheduled while an error is being handled, the error message names that error
      #   and the error is also available via `#cause`
      #
      # @note For ActiveJob Continuation to work without Pro, configure your continuable jobs:
      #   self.resume_options = { wait: 0 }
      #
      # @note For `#retry_on` to work without Pro, configure with:
      #   retry_on SomeError, wait: 0, jitter: 0
      def dispatch_at(job, timestamp)
        # Dispatch at is used by some of the ActiveJob features that actually do not back-off
        # but things go via this API nonetheless.
        return dispatch(job) unless future?(timestamp)

        raise_unsupported_scheduling
      end

      private

      # @param timestamp [Time, Float] time when a job should run
      # @return [Boolean] true when given time is still in the future
      def future?(timestamp)
        timestamp.to_f > Time.now.to_f
      end

      # Refuses to schedule a job in the future, which OSS cannot do without Scheduled Messages
      # @raise [Karafka::Errors::ProFeatureRequiredError]
      def raise_unsupported_scheduling
        raise Errors::ProFeatureRequiredError, <<~ERROR_MESSAGE
          Scheduling jobs in the future requires Karafka Pro with Scheduled Messages.

          If you're using ActiveJob Continuation, configure your jobs with:
            self.resume_options = { wait: 0 }

          If you're using retry_on, configure with:
            retry_on SomeError, wait: 0, jitter: 0
          #{handled_error_details}
        ERROR_MESSAGE
      end

      # When a future job is scheduled while an error is being handled (e.g. Rails `#retry_on`
      # with a wait), names that error, so it is visible without digging into `#cause`
      #
      # @return [String] details of the error being handled or an empty string
      def handled_error_details
        return "" unless $!

        "\nThis job was being scheduled after: #{$!.class}: #{$!.message}"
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
