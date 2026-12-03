# frozen_string_literal: true

module Karafka
  module ActiveJob
    # Dispatcher that sends the ActiveJob job to a proper topic based on the queue name
    class Dispatcher
      include Helpers::ConfigImporter.new(
        deserializer: %i[internal active_job deserializer],
        unrouted_queues_warning: %i[internal active_job unrouted_queues_warning],
        monitor: %i[monitor]
      )

      # Defaults for dispatching. They can be updated by using `#karafka_options` on the job
      DEFAULTS = {
        dispatch_method: :produce_async,
        dispatch_many_method: :produce_many_async
      }.freeze

      # Taken only on the first dispatch to each queue, so it can be shared by all dispatchers
      MUTEX = Mutex.new

      private_constant :DEFAULTS, :MUTEX

      # @param job [ActiveJob::Base] job
      def dispatch(job)
        verify_routing(job)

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
          verify_routing(job)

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
        else
          raise NotImplementedError, <<~ERROR_MESSAGE
            This queueing backend does not support scheduling future jobs.

            If you're using ActiveJob Continuation, configure your jobs with:
              self.resume_options = { wait: 0 }

            If you're using retry_on, configure with:
              retry_on SomeError, wait: 0, jitter: 0

            For full support of delayed job execution, consider using Karafka Pro with Scheduled Messages.
          ERROR_MESSAGE
        end
      end

      private

      # Notifies when a job goes to a queue that no `active_job_topic` of this app routes, as no
      # Karafka process of this app would run it. Each queue name is checked once per process.
      #
      # @param job [ActiveJob::Base] job
      #
      # @note Queues are not marked as checked until routes are drawn, so jobs enqueued before
      #   `karafka.rb` is loaded are checked again later.
      # @note No notification is sent when this app routes no `active_job_topic` at all (an app
      #   that only produces jobs).
      def verify_routing(job)
        return unless unrouted_queues_warning.active

        queue_name = job.queue_name

        return if @checked_queues&.include?(queue_name)
        return if Karafka::App.routes.empty?

        unrouted = MUTEX.synchronize do
          next false if @checked_queues&.include?(queue_name)

          routes = Karafka::App.routes

          next false if routes.empty?

          # Copy-on-write so other threads can read the set without the lock
          @checked_queues = Set[*@checked_queues, queue_name].freeze

          topics = routes.consumer_groups.flat_map do |consumer_group|
            consumer_group.topics.select(&:active_job?)
          end

          !topics.empty? && topics.none? { |topic| routes_queue?(topic, queue_name) }
        end

        return unless unrouted

        monitor.instrument(
          "active_job.queue.unrouted",
          caller: self,
          job: job,
          queue_name: queue_name
        )
      end

      # @param topic [Karafka::Routing::Topic] active job topic
      # @param queue_name [String] job queue name
      # @return [Boolean] does this topic consume jobs of the given queue
      def routes_queue?(topic, queue_name)
        topic.name == queue_name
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
