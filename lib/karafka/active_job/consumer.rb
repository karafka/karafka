# frozen_string_literal: true

module Karafka
  # Namespace for all the ActiveJob related things from within Karafka
  module ActiveJob
    # This is the consumer for ActiveJob that eats the messages enqueued with it one after another.
    # It marks the offset after each message, so we make sure, none of the jobs is executed twice
    class Consumer < Karafka::BaseConsumer
      include Helpers::ConfigImporter.new(
        deserializer: %i[internal active_job deserializer]
      )

      # Fiber-local key holding the id of the job this consumer is executing. The dispatcher
      # uses it to recognize a Rails retry of that job
      EXECUTED_JOB_ID_KEY = :karafka_active_job_executed_job_id

      # Executes the ActiveJob logic
      # @note ActiveJob does not support batches, so we just run one message after another
      def consume
        messages.each do |message|
          break if ::Karafka::App.stopping?

          consume_job(message)

          mark_as_consumed(message)
        end
      end

      private

      # Consumes a message with the job and runs needed instrumentation
      #
      # @param job_message [Karafka::Messages::Message] message with active job
      def consume_job(job_message)
        with_deserialized_job(job_message) do |job|
          tags.add(:job_class, job["job_class"])

          payload = { caller: self, job: job, message: job_message }

          # We publish both to make it consistent with `consumer.x` events
          Karafka.monitor.instrument("active_job.consume", payload)
          Karafka.monitor.instrument("active_job.consumed", payload) do
            execute_job(job)
          end
        end
      end

      # @param job [Hash] deserialized job
      def execute_job(job)
        previous_job_id = Thread.current[EXECUTED_JOB_ID_KEY]
        Thread.current[EXECUTED_JOB_ID_KEY] = job["job_id"]

        ::ActiveJob::Base.execute(job)
      ensure
        Thread.current[EXECUTED_JOB_ID_KEY] = previous_job_id
      end

      # @param job_message [Karafka::Messages::Message] message with active job
      def with_deserialized_job(job_message)
        # We technically speaking could set this as deserializer and reference it from the
        # message instead of using the `#raw_payload`. This is not done on purpose to simplify
        # the ActiveJob setup here
        yield deserializer.deserialize(job_message)
      end
    end
  end
end
