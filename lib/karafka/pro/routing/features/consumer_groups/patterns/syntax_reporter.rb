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
# imply any license or right beyond what is expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

module Karafka
  module Pro
    module Routing
      module Features
        module ConsumerGroups
          class Patterns < Base
            # Reports every active pattern whose syntax the engine of its subscription group reads
            # differently than Ruby, once per pattern per boot.
            #
            # We walk the built subscription groups and not the patterns of the consumer groups,
            # because the group protocol is a property of the subscription group and only the
            # subscription groups hold the effective Kafka config.
            class SyntaxReporter
              # Checks each active pattern and instruments one event per pattern with findings
              def call
                checker = SyntaxChecker.new

                Karafka::App
                  .subscription_groups
                  # Share-group topics carry no patterns API, so only consumer groups have
                  # patterns to check
                  .select { |group, _| group.consumer_group? }
                  .values
                  .flat_map(&:itself)
                  .flat_map { |subscription_group| subscription_group.topics.to_a }
                  .select { |topic| topic.patterns.matcher? }
                  .uniq { |topic| topic.patterns.pattern }
                  .each { |topic| report(checker, topic) }
              end

              private

              # Checks one matcher topic and reports it when an engine reads it differently
              #
              # @param checker [SyntaxChecker] checker shared by all patterns of one run
              # @param topic [Karafka::Routing::Topic] topic of the pattern we check
              def report(checker, topic)
                pattern = topic.patterns.pattern
                subscription_group = topic.subscription_group
                consumer = subscription_group.kafka[:"group.protocol"].to_s.casecmp?("consumer")
                protocol = consumer ? :consumer : :classic
                findings = checker.call(pattern.regexp, protocol)

                return if findings.empty?

                Karafka.monitor.instrument(
                  "routing.pattern.incompatible",
                  caller: self,
                  pattern: pattern,
                  subscription_group: subscription_group,
                  protocol: protocol,
                  findings: findings
                )
              end
            end
          end
        end
      end
    end
  end
end
