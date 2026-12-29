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
          # Offset Metadata Support with a custom deserializer
          class OffsetMetadata < Base
            class << self
              # If needed installs the needed listener and initializes tracker
              #
              # @param config [Karafka::Core::Configurable::Node] app config
              def post_setup(config)
                listener = Karafka::Pro::Processing::ConsumerGroups::OffsetMetadata::Listener.new
                config.internal.connection.rebalance_handlers += [listener]

                Karafka::App.monitor.subscribe("app.running") do
                  # Initialize the tracker prior to becoming multi-threaded
                  Karafka::Processing::ConsumerGroups::InlineInsights::Tracker.instance

                  # The app.running event fires once the clients are built, so this subscription
                  # alone would come after any subscriber from the user setup
                  Karafka.monitor.subscribe(listener)
                end
              end
            end
          end
        end
      end
    end
  end
end
