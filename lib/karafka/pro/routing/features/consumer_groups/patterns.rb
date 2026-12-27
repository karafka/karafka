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
    module Routing
      module Features
        module ConsumerGroups
          # Dynamic topics builder feature.
          #
          # Allows you to define patterns in routes that would then automatically subscribe and
          # start consuming new topics.
          #
          # This feature works by injecting a topic that represents a regexp subscription (matcher)
          # that at the same time holds the builder block for full config of a newly detected topic.
          #
          # We inject a virtual topic to hold settings but also to be able to run validations
          # during boot to ensure consistency of the pattern base setup.
          class Patterns < Base
            # Monitor to which the boot reporting was subscribed, or nil when no setup has
            # subscribed it yet. Keyed on the monitor and not on a flag, so a replaced monitor
            # gets its own subscription. Written only after a successful subscription, so a
            # setup that fails before it can still subscribe on a later run.
            @subscribed_monitor = nil

            class << self
              # Reports the patterns whose syntax the engine of their subscription group reads
              # differently than Ruby, once per boot, before any listener starts.
              #
              # Warmup is the earliest event having the full routing, but an embedded start never
              # warms up, so the same report also runs on `app.running`, which every start
              # reaches. The event that comes first reports and the flag keeps the other silent.
              # A swarm node inherits the flag its supervisor set before forking, so a node never
              # reports the routes its supervisor already reported.
              #
              # @param config [Karafka::Core::Configurable::Node] root node config
              def post_setup(config)
                # A second setup must not subscribe again, or each boot reports every pattern twice
                return if @subscribed_monitor == config.monitor

                reporter = SyntaxReporter.new
                reported = false

                report = lambda do |_event|
                  next if reported

                  # Set before the call so a report that raises cannot run on the other event
                  reported = true

                  reporter.call
                end

                config.monitor.subscribe("app.before_warmup", &report)
                config.monitor.subscribe("app.running", &report)

                @subscribed_monitor = config.monitor
              end
            end
          end
        end
      end
    end
  end
end
