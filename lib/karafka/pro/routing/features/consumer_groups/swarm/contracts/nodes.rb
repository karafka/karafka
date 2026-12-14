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
            module Contracts
              # Contract to validate the shape of the swarm nodes value
              class Nodes < Karafka::Contracts::Base
                configure do |config|
                  config.error_messages = YAML.safe_load_file(
                    File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
                  ).fetch("en").fetch("validations").fetch("routing").fetch("topic")
                end

                nested(:swarm) do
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
              end
            end
          end
        end
      end
    end
  end
end
