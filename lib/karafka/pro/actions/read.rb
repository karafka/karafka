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
      # Base for actions that only read. They get the read-only Admin facade and nothing that
      # could change the cluster or the application state.
      class Read < Base
        arg(
          :fields,
          type: :string,
          description: "Comma-separated fields to return, with dots for nested ones " \
                       "(like `topic,configs.name`). Returns all the fields when not given"
        )

        class << self
          # @return [Symbol] mode of the action
          def mode
            :read
          end
        end

        # @param admin [ReadOnlyAdmin] read-only Admin facade
        def initialize(admin: ReadOnlyAdmin.new)
          super()
          @admin = admin
        end

        private

        attr_reader :admin

        # @param topic_name [String] name of the topic
        # @return [Hash] topic metadata
        # @raise [Errors::NotFoundError] when the topic does not exist
        def find_topic(topic_name)
          # Cluster metadata is used because a single topic metadata request (and reading a topic)
          # may create a topic that does not exist
          info = admin.cluster_info.topics.find { |topic| topic[:topic_name] == topic_name }

          info || raise(Errors::NotFoundError, topic_name)
        end
      end
    end
  end
end
