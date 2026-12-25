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
    # Recurring tasks functionality
    module RecurringTasks
      # Monitor to which the executions logging listener was subscribed, or nil when no setup
      # has subscribed it yet. Keyed on the monitor and not on a flag, so a replaced monitor
      # gets its own listener. Written only after a successful subscription, so a setup that
      # fails before it can still subscribe on a later run.
      @subscribed_monitor = nil

      # Executions logging listener subscribed on @subscribed_monitor, kept so a later setup
      # that disables logging can unsubscribe it. nil together with @subscribed_monitor.
      @subscribed_listener = nil

      # Monitor on which the executed event was registered, or nil when no setup registered
      # it yet. On karafka-core before 2.6.10 a second register_event resets the event's
      # listeners and would drop the ones users subscribed, so it runs at most once per
      # monitor, no matter whether logging is on.
      @registered_monitor = nil

      class << self
        # @return [Schedule, nil] current defined schedule or nil if not defined
        def schedule
          @schedule || define("0.0.0") { nil }
        end

        # Simplified API for schedules definitions and validates the tasks data
        #
        # @param version [String]
        #
        # @example
        #   Karafka::Pro::RecurringTasks.define('1.0.1') do
        #     schedule(id: 'mailer', cron: '* * * * *') do
        #       MailingJob.perform_async
        #     end
        #   end
        def define(version = "1.0.0", &)
          @schedule = Schedule.new(version: version)
          @schedule.instance_exec(&)

          @schedule.each do |task|
            Contracts::Task.new.validate!(
              task.to_h,
              scope: ["recurring_tasks", task.id]
            )
          end

          @schedule
        end

        # Defines nice command methods to dispatch cron requests
        Executor::COMMANDS.each do |command_name|
          class_eval <<~RUBY, __FILE__, __LINE__ + 1
            # @param task_id [String] task to which we want to dispatch command or '*' if to all
            def #{command_name}(task_id)
              Dispatcher.command('#{command_name}', task_id)
            end
          RUBY
        end

        # Below are private APIs

        # Sets up additional config scope, validations and other things
        #
        # @param config [Karafka::Core::Configurable::Node] root node config
        def pre_setup(config)
          # Expand the config with this feature specific stuff
          config.instance_eval do
            setting(:recurring_tasks, default: Setup::Config.config)
          end
        end

        # @param config [Karafka::Core::Configurable::Node] root node config
        def post_setup(config)
          RecurringTasks::Contracts::Config.new.validate!(
            config.to_h,
            scope: %w[config]
          )

          # Initialize empty dummy schedule, so we always have one and so we do not have to
          # deal with a case where there is no schedule
          RecurringTasks.schedule

          # Published after task is successfully executed. Register it at most once per
          # monitor: on karafka-core before 2.6.10 a second register_event resets the
          # event's listeners and would drop the ones users subscribed themselves.
          unless @registered_monitor == config.monitor
            config.monitor.notifications_bus.register_event("recurring_tasks.task.executed")
            @registered_monitor = config.monitor
          end

          if config.recurring_tasks.logging
            # A second setup must not subscribe another listener, or each task run is
            # logged twice.
            return if @subscribed_monitor == config.monitor

            listener = Listener.new
            config.monitor.subscribe(listener)
            @subscribed_monitor = config.monitor
            @subscribed_listener = listener
          elsif @subscribed_monitor == config.monitor
            # A later setup that disables logging must unsubscribe the listener an earlier
            # setup subscribed, or executions would keep being logged despite the setting
            # being off.
            config.monitor.unsubscribe(@subscribed_listener)
            @subscribed_monitor = nil
            @subscribed_listener = nil
          end
        end

        # Basically since we may have custom producers configured that are not the same as the
        # default one, we hold a reference to old pre-fork producer. This means, that when we
        # initialize it again in post-fork, as long as user uses defaults we should re-inherit
        # it from the default config.
        #
        # @param config [Karafka::Core::Configurable::Node]
        # @param pre_fork_producer [WaterDrop::Producer]
        def post_fork(config, pre_fork_producer)
          return unless config.recurring_tasks.producer == pre_fork_producer

          config.recurring_tasks.producer = config.producer
        end
      end
    end
  end
end
