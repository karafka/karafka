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
    module Actions
      # Read-only queries exposed by `karafka query`
      module Queries
        # Cluster id, controller and brokers
        class Cluster < Read
          action_name "cluster"
          description "Cluster id, controller and brokers"
          sources :broker

          # Details of each broker
          BROKER_FIELDS = %i[id host port rack].freeze

          private_constant :BROKER_FIELDS

          returns :cluster_id, controller: BROKER_FIELDS, brokers: BROKER_FIELDS

          # @return [Hash] cluster details
          def call
            cluster = admin.describe_cluster

            {
              cluster_id: cluster[:cluster_id],
              controller: cluster[:controller],
              brokers: cluster[:brokers]
            }
          end
        end
      end
    end
  end
end
