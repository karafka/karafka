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
          class Patterns < Base
            # Namespace for patterns feature contracts
            module Contracts
              # Contract to validate configuration of the patterns feature
              class Topic < Karafka::Contracts::Base
                configure do |config|
                  config.error_messages = YAML.safe_load_file(
                    File.join(Karafka.gem_root, "config", "locales", "pro_errors.yml")
                  ).fetch("en").fetch("validations").fetch("routing").fetch("topic")
                end

                nested(:patterns) do
                  required(:active) { |val| [true, false].include?(val) }
                  required(:type) { |val| %i[matcher discovered regular].include?(val) }
                end

                # Refuse a pattern whose syntax the engine of its subscription group reads
                # differently than Ruby. Such a pattern can match a topic on the engine that the
                # Ruby lookup does not, and the subscription group would then reset on that topic
                # in a loop, so the app must not start with it.
                #
                # The group contract has already validated the regexp of every pattern of the
                # group before this rule runs, so we can use it directly.
                virtual do |data, errors|
                  next unless errors.empty?
                  next unless data[:active]

                  patterns = data[:patterns]
                  next unless patterns[:type] == :matcher

                  pattern = patterns[:pattern]
                  next unless pattern

                  consumer = data[:kafka][:"group.protocol"].to_s.casecmp?("consumer")
                  protocol = consumer ? :consumer : :classic
                  findings = SyntaxChecker.new.call(pattern.regexp, protocol)

                  next if findings.empty?

                  details = findings.map do |finding|
                    suggestion = finding[:suggestion]

                    suggestion ? "#{finding[:syntax]} (use #{suggestion})" : "#{finding[:syntax]} (no simple safe form)"
                  end

                  engine = consumer ? "the libc of this host or RE2/J on the broker" : "the libc of this host"
                  template = config.error_messages["patterns.syntax_format"]

                  [
                    [
                      %i[patterns],
                      format(
                        template,
                        engine: engine,
                        regexp: pattern.regexp.inspect,
                        details: details.join(", ")
                      )
                    ]
                  ]
                end
              end
            end
          end
        end
      end
    end
  end
end
