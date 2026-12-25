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
    # Loader requires and loads all the pro components only when they are needed
    class Loader
      # There seems to be a conflict in between using two Zeitwerk instances and it makes lookups
      # for nested namespaces instead of creating them.
      # We require those not to deal with this and then all works as expected
      FORCE_LOADED = %w[
        active_job/dispatcher
        processing/consumer_groups/jobs/consume_non_blocking
        processing/consumer_groups/strategies/base
        routing/features/base
        routing/features/consumer_groups
        encryption
        encryption/cipher
        encryption/setup/config
        encryption/contracts/config
        encryption/messages/parser
        cli/topics
      ].freeze

      # Zeitwerk pro loader We need to have one per process, that's why it's set as a constant
      PRO_LOADER = Zeitwerk::Loader.new

      private_constant :PRO_LOADER

      # Monitor to which the lag-compensation refresher is subscribed, or nil when none is:
      # no setup has subscribed it yet, or a later setup unsubscribed it. Keyed on the
      # monitor and not on a flag, so a replaced monitor gets its own refresher. Written
      # only after a successful subscription, so a setup that fails before it can still
      # subscribe on a later run.
      @subscribed_monitor = nil

      # Refresher subscribed on @subscribed_monitor, kept so a later setup that disables the
      # feature can unsubscribe it. nil together with @subscribed_monitor.
      @subscribed_refresher = nil

      class << self
        # Requires all the components without using them anywhere
        def require_all
          FORCE_LOADED.each { |file| require_relative(file) }

          PRO_LOADER.push_dir(Karafka.core_root.join("pro"), namespace: Karafka::Pro)
          PRO_LOADER.setup
          PRO_LOADER.eager_load
        end

        # Loads all the pro components and configures them wherever it is expected
        # @param config [Karafka::Core::Configurable::Node] app config that we can alter with pro
        #   components
        def pre_setup_all(config)
          features.each { |feature| feature.pre_setup(config) }

          reconfigure(config)
          expand

          load_topic_features
        end

        # Runs post setup features configuration operations
        #
        # @param config [Karafka::Core::Configurable::Node]
        def post_setup_all(config)
          features.each { |feature| feature.post_setup(config) }

          # We initialize it here so we don't initialize it during multi-threading work
          Processing::ConsumerGroups::SubscriptionGroupsCoordinator.instance

          # Subscribe the paused partitions lags refresher only when the feature is enabled.
          # It is checked post setup as the interval is user-configurable during setup
          if config.internal.statistics.consumer_groups.lag_compensation.interval.zero?
            # A later setup that disables the feature must unsubscribe the refresher an
            # earlier setup subscribed, or it would keep refreshing the long-paused
            # partitions, on every events poll when the interval is 0.
            if @subscribed_monitor == config.monitor
              config.monitor.unsubscribe(@subscribed_refresher)
              @subscribed_monitor = nil
              @subscribed_refresher = nil
            end

            return
          end

          # A second setup must not subscribe another refresher, or every interval would
          # refresh the long-paused partitions twice, doubling the offset queries to Kafka.
          return if @subscribed_monitor == config.monitor

          refresher = Instrumentation::ConsumerGroups::LagCompensation::Refresher.new
          config.monitor.subscribe(refresher)
          @subscribed_monitor = config.monitor
          @subscribed_refresher = refresher
        end

        # Runs operations needed after fork in swarm for features that need it
        #
        # @param config [Karafka::Core::Configurable::Node]
        # @param pre_fork_producer [WaterDrop::Producer] pre fork producer instance that may be
        #   needed to be replaced with newly changed one post-fork.
        def post_fork(config, pre_fork_producer)
          features.each { |feature| feature.post_fork(config, pre_fork_producer) }
        end

        private

        # @return [Array<Module>] extra non-routing related pro features and routing components
        #   that need to have some special configuration stuff injected into config, etc
        def features
          [
            Cleaner,
            Encryption,
            RecurringTasks,
            ScheduledMessages,
            Processing::ConsumerGroups::VirtualPartitions
          ]
        end

        # Sets proper config options to use pro components
        # @param config [::Karafka::Core::Configurable::Node] root config node
        def reconfigure(config)
          icfg = config.internal

          Karafka::Setup::DefaultsInjector.singleton_class.prepend(Setup::DefaultsInjector)

          icfg.cli.contract = Cli::Contracts::Server.new

          # Use manager that supports multiplexing
          icfg.connection.manager = Connection::ConsumerGroups::Manager.new

          icfg.processing.scheduler_class = Processing::Schedulers::Default
          icfg.processing.jobs_queue_class = Processing::ConsumerGroups::JobsQueue

          icfg.processing.consumer_groups.coordinator_class = Processing::ConsumerGroups::Coordinator
          icfg.processing.consumer_groups.errors_tracker_class = Processing::ConsumerGroups::Coordinators::ErrorsTracker
          icfg.processing.consumer_groups.partitioner_class = Processing::ConsumerGroups::Partitioner
          icfg.processing.consumer_groups.executor_class = Processing::ConsumerGroups::Executor
          icfg.processing.consumer_groups.jobs_builder = Processing::ConsumerGroups::JobsBuilder.new
          icfg.processing.consumer_groups.strategy_selector = Processing::ConsumerGroups::StrategySelector.new
          icfg.processing.consumer_groups.expansions_selector = Processing::ConsumerGroups::ExpansionsSelector.new

          icfg.active_job.consumer_class = ActiveJob::Consumer
          icfg.active_job.dispatcher = ActiveJob::Dispatcher.new
          icfg.active_job.job_options_contract = ActiveJob::Contracts::JobOptions.new

          # The decorator is swapped unconditionally as it is a pass-through when the paused
          # partitions lags refreshing is disabled or when there is no refreshed data
          icfg.statistics.consumer_groups.decorator_class = Instrumentation::Callbacks::ConsumerGroups::Decorator

          config.monitor.subscribe(Instrumentation::PerformanceTracker.instance)
        end

        # Adds extra modules to certain classes
        # This expands their functionalities with things that are needed when operating in Pro
        # It is used only when given class is part of the end user API and cannot be swapped by
        # a pluggable component
        def expand
          Karafka::BaseConsumer.include Pro::BaseConsumer
        end

        # Loads the Pro features of Karafka
        # @note Object space lookup is not the fastest but we do it once during boot, so it's ok
        def load_topic_features
          Karafka::Pro::Routing::Features::Base.load_all
        end
      end
    end
  end
end
