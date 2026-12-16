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
    module Instrumentation
      module ConsumerGroups
        # Pro-only statistics decoration setting. When on, the Pro consumer groups statistics
        # decorator decorates only the partitions this consumer fetches, skipping the ones owned
        # by other group members and the topic-level `-1` partition. It injects the setting into
        # the existing `config.internal.statistics.consumer_groups` node so it sits beside
        # `lag_compensation`.
        module FetchedPartitionsOnly
          class << self
            # Adds the `fetched_partitions_only` setting to the consumer groups statistics node
            #
            # @param config [Karafka::Core::Configurable::Node] root node config
            def pre_setup(config)
              config.internal.statistics.consumer_groups.setting(
                :fetched_partitions_only,
                default: false
              )
            end

            # @param config [Karafka::Core::Configurable::Node] root node config
            def post_setup(config)
              Contracts::Config.new.validate!(
                config.to_h,
                scope: %w[config]
              )
            end

            # This feature does not need any changes post-fork
            #
            # @param _config [Karafka::Core::Configurable::Node]
            # @param _pre_fork_producer [WaterDrop::Producer]
            def post_fork(_config, _pre_fork_producer)
              true
            end
          end
        end
      end
    end
  end
end
