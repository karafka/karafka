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
    # Karafka Pro ActiveJob components
    module ActiveJob
      # Pro dispatcher that sends the ActiveJob job to a proper topic based on the queue name
      # and that allows to inject additional options into the producer, effectively allowing for a
      # much better and more granular control over the dispatch and consumption process.
      class Dispatcher < Karafka::ActiveJob::Dispatcher
        include Helpers::ConfigImporter.new(
          deserializer: %i[internal active_job deserializer]
        )

        # Defaults for dispatching They can be updated by using `#karafka_options` on the job
        DEFAULTS = {
          dispatch_method: :produce_async,
          dispatch_many_method: :produce_many_async,
          # We don't create a dummy proc based partitioner as we would have to evaluate it with
          # each job.
          partitioner: nil,
          # Allows for usage of `:key` or `:partition_key`
          partition_key_type: :key,
          # Topic to where this message should go when using scheduled messages. When defined,
          # it is used for every job scheduled for the future. If not defined it will raise an
          # error.
          scheduled_messages_topic: nil,
          # Allows for setting a callable producer since at the moment of defining the class,
          # variants may not be available
          #
          # We do not initialize it with `-> { Karafka.producer }` so we do not have to call it
          #   each time for the defaults to preserve CPU cycles.
          #
          # We also do **not** cache the execution of this producer lambda because we want to
          # support job args based producer selection
          producer: nil
        }.freeze

        private_constant :DEFAULTS

        # @param job [ActiveJob::Base] job
        def dispatch(job)
          producer(job).public_send(
            fetch_option(job, :dispatch_method, DEFAULTS),
            dispatch_details(job).merge!(
              topic: job.queue_name,
              payload: serialize_job(job)
            )
          )
        end

        # Bulk dispatches multiple jobs using the Rails 7.1+ API
        #
        # @param jobs [Array<ActiveJob::Base>] jobs we want to dispatch
        #
        # @note Jobs scheduled for the future go to the scheduled messages topic as envelopes,
        #   the same way `#dispatch_at` sends them. The rest of the batch is dispatched directly.
        def dispatch_many(jobs)
          # First level is type of dispatch and second is the producer we want to use to dispatch
          dispatches = Hash.new do |hash, key|
            hash[key] = Hash.new do |hash2, key2|
              hash2[key2] = []
            end
          end

          jobs.each do |job|
            d_method = fetch_option(job, :dispatch_many_method, DEFAULTS)
            producer = producer(job)
            scheduled_at = job.scheduled_at

            message = dispatch_details(job).merge!(
              topic: job.queue_name,
              payload: serialize_job(job)
            )

            if scheduled_at && future?(scheduled_at)
              message = schedule(job, message, scheduled_at)
            end

            dispatches[d_method][producer] << message
          end

          dispatches.each do |d_method, producers|
            producers.each do |producer, messages|
              producer.public_send(
                d_method,
                messages
              )
            end
          end
        end

        # Will enqueue a job to run in the future
        #
        # @param job [Object] job we want to enqueue
        # @param timestamp [Time] time when job should run
        def dispatch_at(job, timestamp)
          # If request is in the past, we can dispatch it directly without any envelope wrapping
          # and proxy pass via scheduled messages. This improves latency and also allows for things
          # like immediate continuation to work without having to have scheduled messages
          return dispatch(job) unless future?(timestamp)

          target_message = dispatch_details(job).merge!(
            topic: job.queue_name,
            payload: serialize_job(job)
          )

          producer(job).public_send(
            fetch_option(job, :dispatch_method, DEFAULTS),
            schedule(job, target_message, timestamp)
          )
        end

        private

        # Wraps a job dispatch with the Scheduled Messages envelope, so it dispatches at the
        # given time and not right away
        #
        # @param job [ActiveJob::Base] job we want to schedule
        # @param message [Hash] message hash with the dispatch details of the job
        # @param timestamp [Time, Float] time when the job should run
        # @return [Hash] message wrapped with the scheduled messages envelope
        def schedule(job, message, timestamp)
          Pro::ScheduledMessages.schedule(
            message: message,
            epoch: timestamp.to_i,
            envelope: {
              # Select the scheduled messages proxy topic
              topic: fetch_option(job, :scheduled_messages_topic, DEFAULTS)
            }
          )
        end

        # Selects the producer based on options. If callable `:producer` is defined, it will use
        # it. If not, will just use the `Karafka.producer`.
        #
        # @param job [ActiveJob::Base] job instance
        # @return [WaterDrop::Producer, WaterDrop::Producer::Variant] producer or a variant
        def producer(job)
          dynamic_producer = fetch_option(job, :producer, DEFAULTS)

          dynamic_producer ? dynamic_producer.call(job) : Karafka.producer
        end

        # @param job [ActiveJob::Base] job instance
        # @return [Hash] hash with dispatch details to which we merge topic and payload
        def dispatch_details(job)
          partitioner = fetch_option(job, :partitioner, DEFAULTS)
          key_type = fetch_option(job, :partition_key_type, DEFAULTS)

          return {} unless partitioner

          {
            key_type => partitioner.call(job)
          }
        end
      end
    end
  end
end
