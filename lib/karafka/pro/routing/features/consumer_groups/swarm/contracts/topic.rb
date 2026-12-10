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
          class Swarm < Base
            # Namespace for swarm contracts
            module Contracts
              # Contract to validate configuration of the swarm feature
              class Topic < Karafka::Contracts::Base
                configure do |config|
                  config.error_messages = YAML.safe_load_file(
                    File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
                  ).fetch("en").fetch("validations").fetch("routing").fetch("topic")
                end

                nested(:swarm) do
                  required(:active) { |val| val == true }

                  required(:nodes) do |val|
                    next true if val.is_a?(Range)
                    next true if val.is_a?(Array) && !val.empty? && val.all?(Integer)
                    next false unless val.is_a?(Hash)
                    next false if val.empty?
                    next false unless val.keys.all?(Integer)

                    values = val.values

                    next true if values.all? { |ps| ps.is_a?(Array) && ps.all?(Integer) }

                    # Partitions ranges are expanded per partition, so they need to be closed
                    values.all? do |ps|
                      next true if ps == []

                      ps.is_a?(Range) && ps.begin.is_a?(Integer) && ps.end.is_a?(Integer)
                    end
                  end
                end

                # A node id outside 0...nodes_count is never reached. Reject when it holds
                # partitions (they would never be consumed) or when no node id is reachable at
                # all. For a range or array of node ids, one reachable node is enough.
                virtual do |data, errors|
                  next unless errors.empty?

                  nodes = data[:swarm][:nodes]
                  nodes_count = Karafka::App.config.swarm.nodes

                  lost =
                    nodes.is_a?(Hash) &&
                    nodes.any? do |node_id, ps|
                      next false if node_id >= 0 && node_id < nodes_count

                      # `any?` is O(1) for arrays and for non-empty numeric ranges and is
                      # false for empty ones, inclusive (`3..2`) or exclusive (`3...3`)
                      ps.any?
                    end

                  reachable =
                    if nodes.is_a?(Hash)
                      nodes.keys.any? { |node_id| node_id >= 0 && node_id < nodes_count }
                    else
                      nodes_count.times.any? { |node_id| nodes.include?(node_id) }
                    end

                  next if reachable && !lost

                  [[%i[swarm_nodes], :with_non_existent_nodes]]
                end
              end
            end
          end
        end
      end
    end
  end
end
