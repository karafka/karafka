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

# When we assign a set of partitions and distribute it in swarm with partitions ranges, the
# ranges should cover exactly the assigned partitions

setup_karafka do |config|
  config.swarm.nodes = 3
end

errors = []

[
  # Partitions 4 and 5 are assigned but not allocated
  [0..5, { 0 => 0..1, 1 => 2..2, 2 => 3..3 }],
  # Partition 4 is allocated but not assigned
  [0..3, { 0 => 0..2, 1 => 3..3, 2 => 4..4 }]
].each_with_index do |(partitions, nodes), index|
  begin
    draw_routes(create_topics: false) do
      consumer_group "regular#{index}" do
        topic :a do
          consumer Class.new(Karafka::BaseConsumer)
          assign(partitions)
          swarm(nodes: nodes)
        end
      end
    end
  rescue Karafka::Errors::InvalidConfigurationError => e
    errors << e.message
  end

  clear_app_draws
end

assert_equal 2, errors.size
assert errors.first.include?("not allocated")
assert errors.last.include?("not assigned")

draw_routes(create_topics: false) do
  topic :a do
    consumer Class.new(Karafka::BaseConsumer)
    assign(0..5)
    swarm(nodes: { 0 => 0..1, 1 => 2..3, 2 => 4..5 })
  end
end
