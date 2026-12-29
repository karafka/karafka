# frozen_string_literal: true

module Karafka
  module Instrumentation
    # Namespace for vendor specific instrumentation
    module Vendors
      # Datadog specific instrumentation
      module Datadog
        # A karafka's logger listener for Datadog. It depends on the 'ddtrace' gem
        class LoggerListener
          include Karafka::Core::Configurable
          extend Forwardable

          def_delegators :config, :client, :service_name

          # `Datadog::Tracing` client that we should use to trace stuff
          setting :client

          # See https://docs.datadoghq.com/tracing/trace_collection/dd_libraries/ruby
          setting :service_name, default: nil

          configure

          # Log levels that we use in this particular listener
          USED_LOG_LEVELS = %i[
            info
            warn
            error
            fatal
          ].freeze

          private_constant :USED_LOG_LEVELS

          # @param block [Proc] configuration block
          def initialize(&block)
            configure
            setup(&block) if block
            @job_types_cache = {}.freeze
            @job_types_mutex = Mutex.new
            @span_key = :"karafka_datadog_logger_listener_span_#{object_id}"
            @dd_patch_checked = false
            @dd_patch_mutex = Mutex.new
          end

          # @note We define this alias to be consistent with `WaterDrop#setup`
          def setup(&)
            configure(&)
          end

          # Prints info about the fact that a given job has started
          #
          # @param event [Karafka::Core::Monitoring::Event] event details including payload
          def on_worker_process(event)
            check_dd_patch unless @dd_patch_checked

            current_span = client.trace("karafka.consumer", service: service_name)
            # Worker runs one job at a time, so this span is the one to finish for this job
            Thread.current[@span_key] = current_span
            push_tags

            job = event[:job]
            job_type = fetch_job_type(job.class)
            consumer = job.executor.topic.consumer
            topic = job.executor.topic.name

            current_span.resource = "#{consumer}##{job.class.action}"
            info "[#{job.id}] #{job_type} job for #{consumer} on #{topic} started"

            pop_tags
          end

          # Prints info about the fact that a given job has finished
          #
          # @param event [Karafka::Core::Monitoring::Event] event details including payload
          def on_worker_processed(event)
            push_tags

            job = event[:job]
            time = event[:time]
            job_type = job.class.to_s.split("::").last
            consumer = job.executor.topic.consumer
            topic = job.executor.topic.name

            info "[#{job.id}] #{job_type} job for #{consumer} on #{topic} finished in #{time}ms"

            finish_span

            pop_tags
          end

          # Finishes the job span also when `worker.processed` was not published, e.g. after an
          # error rescued as `consumer.wrap.error` or `worker.process.error`
          #
          # @param _event [Karafka::Core::Monitoring::Event] event details including payload
          def on_worker_completed(_event)
            finish_span
          end

          # There are many types of errors that can occur in many places, but we provide a single
          # handler for all of them to simplify error instrumentation.
          # @param event [Karafka::Core::Monitoring::Event] event details including payload
          def on_error_occurred(event)
            push_tags

            error = event[:error]
            (Thread.current[@span_key] || client.active_span)&.set_error(error)

            case event[:type]
            when "consumer.initialized.error"
              error "Consumer initialized error: #{error}"
            when "consumer.wrap.error"
              error "Consumer wrap failed due to an error: #{error}"
            when "consumer.consume.error"
              error "Consumer consuming error: #{error}"
            when "consumer.revoked.error"
              error "Consumer on revoked failed due to an error: #{error}"
            when "consumer.idle.error"
              error "Consumer idle failed due to an error: #{error}"
            when "consumer.shutdown.error"
              error "Consumer on shutdown failed due to an error: #{error}"
            when "consumer.tick.error"
              error "Consumer on tick failed due to an error: #{error}"
            when "consumer.eofed.error"
              error "Consumer on eofed failed due to an error: #{error}"
            when "consumer.after_consume.error"
              error "Consumer on after_consume failed due to an error: #{error}"
            when "worker.process.error"
              fatal "Worker processing failed due to an error: #{error}"
            when "connection.listener.fetch_loop.error"
              error "Listener fetch loop error: #{error}"
            when "swarm.supervisor.error"
              fatal "Swarm supervisor crashed due to an error: #{error}"
            when "runner.call.error"
              fatal "Runner crashed due to an error: #{error}"
            when "app.stopping.error"
              active_listeners = event.payload[:active_listeners]
              alive_workers = event.payload[:alive_workers]

              error "Forceful Karafka server stop with: " \
                    "#{alive_workers.size} active workers and " \
                    "#{active_listeners.size} active listeners"
            when "app.forceful_stopping.error"
              error "Forceful shutdown error occurred: #{error}"
            when "librdkafka.error"
              error "librdkafka internal error occurred: #{error}"
            when "callbacks.statistics.error"
              error "callbacks.statistics processing failed due to an error: #{error}"
            when "callbacks.error.error"
              error "callbacks.error processing failed due to an error: #{error}"
            # Those will only occur when retries in the client fail and when they did not stop
            # after back-offs
            when "connection.client.poll.error"
              error "Data polling error occurred: #{error}"
            when "connection.client.acknowledgement.error"
              error "Share group acknowledgements rejected: #{error}"
            when "callbacks.acknowledgement_commit.error"
              error "callbacks.acknowledgement_commit processing failed due to an error: #{error}"
            when "connection.client.rebalance_callback.error"
              error "Rebalance callback error occurred: #{error}"
            when "connection.client.unsubscribe.error"
              error "Client unsubscribe error occurred: #{error}"
            when "connection.client.commit_offsets.error"
              error "Offsets commit error occurred: #{error}"
            when "callbacks.offset_commit.error"
              error "callbacks.offset_commit processing failed due to an error: #{error}"
            when "parallel_segments.reducer.error"
              error "Parallel segments reducer error occurred: #{error}"
            when "parallel_segments.partitioner.error"
              error "Parallel segments partitioner error occurred: #{error}"
            when "virtual_partitions.partitioner.error"
              error "Virtual partitions partitioner error occurred: #{error}"
            when "lag_compensation.refresher.error"
              warn "Lag compensation refresher error occurred: #{error}"
            else
              error "#{event[:type]} error occurred: #{error}"
            end

            pop_tags
          end

          USED_LOG_LEVELS.each do |log_level|
            define_method log_level do |*args|
              Karafka.logger.send(log_level, *args)
            end
          end

          # Pushes datadog's tags to the logger
          # This is required when tracing log lines asynchronously to correlate logs of the same
          # process together
          def push_tags
            return unless Karafka.logger.respond_to?(:push_tags)

            Karafka.logger.push_tags(client.log_correlation)
          end

          # Pops datadog's tags from the logger
          # This is required when tracing log lines asynchronously to avoid the logs of the
          # different processes to be correlated
          def pop_tags
            return unless Karafka.logger.respond_to?(:pop_tags)

            Karafka.logger.pop_tags
          end

          private

          # Finishes the span opened for the current job of this worker thread, not the active one,
          # which may belong to another integration (dd-trace-rb Karafka patch)
          def finish_span
            span = Thread.current[@span_key]

            return unless span

            Thread.current[@span_key] = nil
            span.finish
          end

          # Warns once when the dd-trace-rb Karafka integration is active as well. It is checked on
          # the first job because dd-trace-rb may patch Karafka late (e.g. from a Rails railtie).
          def check_dd_patch
            @dd_patch_mutex.synchronize do
              return if @dd_patch_checked

              @dd_patch_checked = true

              return unless defined?(::Datadog::Tracing::Contrib::Karafka::Patcher)
              # `patched?` is also true when the patch raised
              return unless ::Datadog::Tracing::Contrib::Karafka::Patcher.patch_successful

              warn(
                "dd-trace-rb Karafka integration is active together with the Karafka Datadog " \
                "LoggerListener. Both trace consumer jobs, which duplicates spans. " \
                "Use only one of them."
              )
            end
          end

          # Takes the job class and extracts the job type.
          # @param job_class [Class] job class
          # @return [String]
          # @note Workers call it concurrently. The cache is a frozen Hash replaced as a whole under
          #   a mutex on a miss (copy-on-write), so lock-free reads always see a complete Hash, also
          #   on Ruby engines without a GVL (JRuby). Misses happen once per job class.
          def fetch_job_type(job_class)
            @job_types_cache[job_class] || cache_job_type(job_class)
          end

          # Builds the job type and stores it in a new frozen copy of the cache
          # @param job_class [Class] job class
          # @return [String]
          def cache_job_type(job_class)
            @job_types_mutex.synchronize do
              @job_types_cache[job_class] || begin
                job_type = job_class.to_s.split("::").last
                @job_types_cache = @job_types_cache.merge(job_class => job_type).freeze
                job_type
              end
            end
          end
        end
      end
    end
  end
end
