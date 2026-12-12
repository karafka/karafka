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

# Karafka should fail when a node id that no process can reach gets partitions, because nothing
# would ever consume them. It applies to arrays and to ranges of partitions ids alike.
setup_karafka do |config|
  config.swarm.nodes = 3
end

errors = []

[{ 0 => [0, 1], 5 => [2, 3] }, { 0 => 0..1, 5 => 2..3 }].each_with_index do |nodes, index|
  begin
    draw_routes(create_topics: false) do
      consumer_group "regular#{index}" do
        topic "t1" do
          assign(0..3)
          swarm(nodes: nodes)
          consumer Class.new(Karafka::BaseConsumer)
        end
      end
    end
  rescue Karafka::Errors::InvalidConfigurationError => e
    errors << e.message
  end

  clear_app_draws
end

assert_equal 2, errors.size
assert(errors.all? { |message| message.include?("unreachable") })
