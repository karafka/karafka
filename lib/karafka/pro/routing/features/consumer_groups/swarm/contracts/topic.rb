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

                    next false unless values.all? { |ps| ps.is_a?(Array) || ps.is_a?(Range) }
                    next true if values.flatten.all?(Integer)
                    next true if values.flatten.all?(Range)

                    false
                  end
                end

                # Make sure that if range is defined it fits number of nodes (except infinity)
                # As it may be a common error to accidentally define a node that will never be
                # reached
                virtual do |data, errors|
                  next unless errors.empty?

                  nodes = data[:swarm][:nodes]
                  # Hash can be used when we use direct assignments. In such cases nodes ids are
                  # keys in the hash and values are partitions
                  nodes = nodes.keys if nodes.is_a?(Hash)

                  # Defaults. `#include?` and not `#first` as a beginless range has no first node
                  next if nodes.include?(0) && nodes.include?(Float::INFINITY)

                  # If our expectation towards which node should run things matches at least one
                  # node, then it's ok
                  next if Karafka::App.config.swarm.nodes.times.any? do |node_id|
                    nodes.include?(node_id)
                  end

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
