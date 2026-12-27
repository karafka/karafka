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
      module Contracts
        # Future message expected format.
        #
        # Our envelope always needs to comply with this format, otherwise we won't have enough
        # details to be able to dispatch the message
        class Message < Karafka::Contracts::Base
          configure do |config|
            config.error_messages = YAML.safe_load_file(
              File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
            ).fetch("en").fetch("validations").fetch("scheduled_messages_message")
          end

          # Headers we expect in each message of type "schedule" that goes to our scheduled
          # messages topic
          EXPECTED_SCHEDULE_HEADERS = %w[
            schedule_schema_version
            schedule_target_epoch
            schedule_source_type
            schedule_target_topic
          ].freeze

          # Headers we expect in each message of type "cancel"
          EXPECTED_CANCEL_HEADERS = %w[
            schedule_schema_version
            schedule_source_type
          ].freeze

          # Upper bound (in seconds) for how far ahead a schedule may target: 100 years.
          # schedule_target_epoch is Unix time in seconds; anything beyond this is almost certainly
          # a unit mistake (for example milliseconds passed as seconds, ~1000x too large). We reject
          # it here so it fails loudly at publish time instead of being silently dropped by the
          # consumer.
          MAX_FUTURE_INTERVAL = 100 * 365 * 24 * 60 * 60

          private_constant :MAX_FUTURE_INTERVAL

          required(:key) { |val| val.is_a?(String) && val.size.positive? }

          # Ensure that schedule has all correct keys and that others have other related data
          required(:headers) do |val|
            next false unless val.is_a?(Hash)

            if val["schedule_source_type"] == "schedule"
              (val.keys & EXPECTED_SCHEDULE_HEADERS).size >= 4
            else
              (val.keys & EXPECTED_CANCEL_HEADERS).size >= 2
            end
          end

          # Make sure, that schedule_target_epoch is not older than grace period behind us.
          # While this is not ideal verification of scheduling stuff in past, at leats it will
          # prevent user errors when they schedule at 0, etc
          virtual do |data, errors|
            next unless errors.empty?

            # Validate epoch only for schedules
            next unless data[:headers]["schedule_source_type"] == "schedule"

            epoch_time = data[:headers].fetch("schedule_target_epoch").to_i

            # We allow for small lag as those will be dispatched but we should prevent dispatching
            # in the past in general as often it is a source of errors
            if epoch_time < Time.now.to_i - 10
              next [[[:headers], :schedule_target_epoch_in_the_past]]
            end

            # Reject epochs implausibly far ahead (e.g. milliseconds passed as seconds), which would
            # otherwise validate here and then be silently dropped by the consumer, never scheduled
            next if epoch_time <= Time.now.to_i + MAX_FUTURE_INTERVAL

            [[[:headers], :schedule_target_epoch_too_far_in_future]]
          end

          # Makes sure, that the target envelope topic we dispatch to is a scheduled messages topic
          virtual do |data, errors|
            next unless errors.empty?

            # Scheduled messages is a consumer-group feature, so only consumer-group topics are
            # considered: share-group topics do not respond to `scheduled_messages?`.
            scheduled_topics = Karafka::App
              .routes
              .consumer_groups
              .flat_map(&:topics)
              .flat_map(&:to_a)
              .select(&:scheduled_messages?)
              .map(&:name)

            topic_name = data[:topic].to_s

            unless scheduled_topics.include?(topic_name)
              next [[[:topic], :not_a_scheduled_messages_topic]]
            end

            # States topics are marked as scheduled messages topics but are never consumed, so
            # anything scheduled to them would never dispatch. Their names are always built from
            # a messages topic name with the configured postfix.
            states_postfix = Karafka::App.config.scheduled_messages.states_postfix

            next unless scheduled_topics.any? { |name| "#{name}#{states_postfix}" == topic_name }

            [[[:topic], :states_topic_not_allowed]]
          end
        end
      end
    end
  end
end
