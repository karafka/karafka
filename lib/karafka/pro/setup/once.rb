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
    module Setup
      # Remembers which one-time setup steps already ran for a monitor, so a repeated
      # `Karafka::App.setup` does not run them twice.
      #
      # Each step remembers the monitor it last ran for instead of a plain flag, so a replaced
      # monitor gets its own run of every step. What a step does and when a feature needs it
      # stays with the feature that uses it.
      class Once
        include Singleton

        # Monitor a step last ran for and the listener it subscribed to that monitor. The
        # listener is nil for a step that is not a subscription.
        State = Struct.new(:monitor, :listener)

        private_constant :State

        # Subscribes the listener built in the block to the monitor, unless this step already
        # subscribed one to it.
        #
        # @param monitor [Karafka::Instrumentation::Monitor] monitor of the config being set up
        # @param step [Symbol] name of this step, unique across the features using it
        #
        # @note The block does not run and nothing is remembered when this step already
        #   subscribed to this monitor. Nothing is remembered when the subscription raises, so
        #   a later setup tries again.
        def subscribe(monitor, step)
          state = @steps[step]
          return if state && state.monitor == monitor

          listener = yield
          monitor.subscribe(listener)
          @steps[step] = State.new(monitor, listener)
        end

        # Unsubscribes the listener this step subscribed to the monitor and forgets it, so a
        # later setup that enables the feature again subscribes exactly one. Does nothing when
        # this step subscribed nothing to this monitor.
        #
        # @param monitor [Karafka::Instrumentation::Monitor] monitor of the config being set up
        # @param step [Symbol] name of this step, unique across the features using it
        def unsubscribe(monitor, step)
          state = @steps[step]
          return unless state && state.monitor == monitor

          monitor.unsubscribe(state.listener)
          @steps.delete(step)
        end

        # Runs the block for the monitor, unless this step already ran for it.
        #
        # @param monitor [Karafka::Instrumentation::Monitor] monitor of the config being set up
        # @param step [Symbol] name of this step, unique across the features using it
        #
        # @note Nothing is remembered when the block raises, so a later setup tries again.
        def run(monitor, step)
          state = @steps[step]
          return if state && state.monitor == monitor

          yield
          @steps[step] = State.new(monitor, nil)
        end

        private

        # Initializes the memo with no step recorded yet
        def initialize
          @steps = {}
        end
      end
    end
  end
end
