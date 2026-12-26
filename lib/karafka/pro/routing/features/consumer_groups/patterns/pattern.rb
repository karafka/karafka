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
            # Karafka topic pattern object
            # It represents a topic that is not yet materialized and that contains a name that is a
            # regexp and not a "real" value. Underneath we define a dynamic topic, that is not
            # active, that can be a subject to normal flow validations, etc.
            class Pattern
              # Pattern regexp
              attr_reader :regexp

              # Regexp used by the Ruby lookup to match topic names. Built from `regexp_string`
              # so it anchors exactly like the subscription librdkafka gets. The regexp options
              # apply to this Ruby lookup only: librdkafka receives the source without them.
              attr_reader :lookup_regexp

              # Each pattern has its own "topic" that we use as a routing reference that we define
              # with non-existing topic for the routing to correctly pick it up for operations
              # Virtual topic name for initial subscription
              attr_reader :name

              # Associated created virtual topic reference
              attr_accessor :topic

              # Config for real-topic configuration during injection
              attr_reader :config

              # @param name [String, Symbol, nil] name or the regexp for building the topic name or
              #   nil if we want to make it based on the regexp content
              # @param regexp [Regexp] regular expression to match topics
              # @param config [Proc] config for topic bootstrap
              def initialize(name, regexp, config)
                @regexp = regexp
                @lookup_regexp = build_lookup_regexp
                # This name is also used as the underlying matcher topic name
                #
                # It can be used provided by the user in case user wants to use exclusions of topics
                # or we can generate it if irrelevant.
                #
                # We generate it based on the regexp so within the same consumer group they are
                # always unique (checked by topic validations)
                #
                # This will not prevent users from creating a different regexps matching the same
                # topic but this minimizes simple mistakes
                #
                # This sub-part of SHA-256 should be unique enough and short enough to use here
                digest = Digest::SHA256.hexdigest(safe_regexp.source)[8..16]
                @name = name ? name.to_s : "karafka-pattern-#{digest}"
                @config = config
              end

              # Keeps the lookup regexp in sync with a reassigned regexp
              #
              # @param regexp [Regexp] regular expression to match topics
              def regexp=(regexp)
                @regexp = regexp
                @lookup_regexp = build_lookup_regexp
              end

              # @return [String] defined regexp representation as a string that is compatible with
              #   librdkafka expectations. We use it as a subscription name for initial patterns
              #   subscription start.
              def regexp_string
                "^#{safe_regexp.source}"
              end

              # @return [Hash] hash representation of this routing pattern
              def to_h
                {
                  regexp: regexp,
                  name: name,
                  regexp_string: regexp_string
                }.freeze
              end

              private

              # @return [Regexp] the anchored lookup regexp built from the current regexp,
              #   keeping its options and timeout
              def build_lookup_regexp
                Regexp.new(regexp_string, safe_regexp.options, timeout: safe_regexp.timeout)
              end

              # Since pattern building happens before validations and we rely internally on the fact
              # that regexp is provided and nothing else, we here "sanitize" the regexp for our
              # internal usage. Karafka will not run anyhow because our post-routing contracts will
              # prevent it from running but internally in this component we need to ensure, that
              # prior to the validations we operate on a regexp
              #
              # @return [Regexp] returns a regexp always even if what we've received was not a
              #   regexp
              def safe_regexp
                # This regexp will never match anything
                regexp.is_a?(Regexp) ? regexp : /$a/
              end
            end
          end
        end
      end
    end
  end
end
