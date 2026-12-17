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
          class Expiring < Base
            # Namespace for expiring messages contracts
            module Contracts
              # Contract to validate configuration of the expiring feature
              class Topic < Karafka::Contracts::Base
                configure do |config|
                  config.error_messages = YAML.safe_load_file(
                    File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
                  ).fetch("en").fetch("validations").fetch("routing").fetch("topic")
                end

                nested(:expiring) do
                  required(:active) { |val| [true, false].include?(val) }
                  required(:ttl) { |val| val.nil? || (val.is_a?(Integer) && val.positive?) }
                  required(:dispatch_to) do |val|
                    val.nil? || (val.is_a?(String) && Karafka::Contracts::TOPIC_NAME_REGEXP.match?(val))
                  end
                end

                # Forwarding expired messages back to their own topic would make them expire and
                # be forwarded again in a loop
                virtual do |data, errors|
                  next unless errors.empty?
                  next unless data[:expiring][:dispatch_to] == data[:name]

                  [[%i[expiring dispatch_to], :same_as_topic]]
                end

                # Without a ttl there is no expiring filter that could pick messages to forward
                virtual do |data, errors|
                  next unless errors.empty?
                  next if data[:expiring][:active]
                  next if data[:expiring][:dispatch_to].nil?

                  [[%i[expiring dispatch_to], :without_ttl]]
                end
              end
            end
          end
        end
      end
    end
  end
end
