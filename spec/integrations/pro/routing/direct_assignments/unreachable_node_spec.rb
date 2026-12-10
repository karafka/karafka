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
# imply any license or right beyond what is expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# A node id at or above config.swarm.nodes that holds partitions is never reached, so those
# partitions would never be consumed. The routing must reject it even when another node is
# valid. Both arrays and ranges of partitions apply.

setup_karafka do |config|
  config.swarm.nodes = 3
end

error = nil

begin
  draw_routes(create_topics: false) do
    topic :a do
      consumer Class.new(Karafka::BaseConsumer)
      assign(0..3)
      swarm(
        nodes: {
          0 => [0, 1],
          5 => [2, 3]
        }
      )
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  error = e
end

assert(!!error)
assert(error.message.include?("unreachable"))

clear_app_draws

error = nil

begin
  draw_routes(create_topics: false) do
    topic :a do
      consumer Class.new(Karafka::BaseConsumer)
      assign(0..3)
      swarm(
        nodes: {
          0 => 0..1,
          5 => 2..3
        }
      )
    end
  end
rescue Karafka::Errors::InvalidConfigurationError => e
  error = e
end

assert(!!error)
assert(error.message.include?("unreachable"))
