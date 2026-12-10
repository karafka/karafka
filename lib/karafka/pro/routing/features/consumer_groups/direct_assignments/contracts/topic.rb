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
          class DirectAssignments < Base
            # Namespace for direct assignments feature contracts
            module Contracts
              # Contract to validate configuration of the direct assignments topic feature
              class Topic < Karafka::Contracts::Base
                configure do |config|
                  config.error_messages = YAML.safe_load_file(
                    File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
                  ).fetch("en").fetch("validations").fetch("routing").fetch("topic")
                end

                nested(:direct_assignments) do
                  required(:active) { |val| [true, false].include?(val) }

                  required(:partitions) do |val|
                    next true if val == true
                    next false unless val.is_a?(Hash)
                    next false unless val.keys.all?(Integer)
                    next false unless val.values.all?(true)

                    true
                  end
                end

                virtual do |data, errors|
                  next unless errors.empty?

                  direct_assignments = data[:direct_assignments]
                  partitions = direct_assignments[:partitions]

                  next unless direct_assignments[:active]
                  next unless partitions.is_a?(Hash)
                  next unless partitions.empty?

                  [[%i[direct_assignments], :active_but_empty]]
                end

                # A partition listed on more than one node would be assigned to two nodes and
                # never consumed as expected. Only run on the shapes the swarm nodes rule accepts
                # (all Integer arrays, or all closed ranges or empty), so an invalid shape keeps
                # its own shape error instead of this one.
                virtual do |data, errors|
                  next unless errors.empty?

                  direct_assignments = data[:direct_assignments]
                  swarm = data[:swarm]

                  next unless direct_assignments[:active]
                  next unless swarm[:active]

                  nodes = swarm[:nodes]

                  next unless nodes.is_a?(Hash)

                  values = nodes.values

                  arrays = values.all? do |ps|
                    ps.is_a?(Array) && ps.all?(Integer)
                  end

                  # Partitions ranges are expanded per partition, so they need to be closed
                  ranges = values.all? do |ps|
                    next true if ps == []

                    ps.is_a?(Range) && ps.begin.is_a?(Integer) && ps.end.is_a?(Integer)
                  end

                  next unless arrays || ranges

                  partitions = values.flat_map do |ps|
                    ps.is_a?(Range) ? ps.to_a : ps
                  end

                  next if partitions.size == partitions.uniq.size

                  [[%i[direct_assignments], :swarm_duplicated_partitions]]
                end

                # Make sure that when we use swarm, all requested partitions have allocation
                # We cannot assign partitions and then not allocate them in swarm mode
                # If this is the case, they should not be assigned in the first place
                virtual do |data, errors|
                  next unless errors.empty?

                  direct_assignments = data[:direct_assignments]
                  swarm = data[:swarm]

                  next unless direct_assignments[:active]
                  next unless swarm[:active]

                  nodes = swarm[:nodes]

                  next unless nodes.is_a?(Hash)
                  # Can be true for all partitions assignment and in this case we do not check
                  next unless direct_assignments[:partitions].is_a?(Hash)

                  direct_partitions = direct_assignments[:partitions].keys
                  swarm_partitions = nodes.values.flatten

                  next unless swarm_partitions.all?(Integer)
                  next if direct_partitions.sort == swarm_partitions.sort

                  # If we assigned more partitions than we distributed in swarm
                  if (direct_partitions - swarm_partitions).size.positive?
                    [[%i[direct_assignments], :swarm_not_complete]]
                  else
                    [[%i[direct_assignments], :swarm_overbooked]]
                  end
                end

                # Make sure that direct assignments are not used together with patterns as we
                # cannot apply patterns on direct assignments
                virtual do |data, errors|
                  next unless errors.empty?

                  direct_assignments = data[:direct_assignments]
                  patterns = data[:patterns]

                  next unless direct_assignments[:active]
                  next unless patterns[:active]

                  [[%i[direct_assignments], :patterns_active]]
                end
              end
            end
          end
        end
      end
    end
  end
end
