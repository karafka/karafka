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
      # Runs registered actions and wraps their output (or failure) in a `Result`. Shared by all
      # the adapters, so each of them validates, instruments and reports the same way.
      class Runner
        include Karafka::Core::Helpers::Time

        # Error messages may contain data from payloads, so we only expose their beginning
        MAX_ERROR_MESSAGE_SIZE = 500

        private_constant :MAX_ERROR_MESSAGE_SIZE

        # @param adapter [String] name of the interface running the actions (like `cli`)
        # @param registry [Registry] registry with actions we can run
        def initialize(adapter:, registry: Actions.registry)
          @adapter = adapter
          @registry = registry
        end

        # @param name [String] name of the action
        # @param args [Hash] action arguments
        # @return [Result] action result
        def call(name, args = {})
          payload = { action: name.to_s, args: args, adapter: @adapter }

          Karafka.monitor.instrument("action.executed", payload) do
            payload[:result] = execute(name.to_s, args)
          end
        end

        private

        # @param name [String] name of the action
        # @param args [Hash] action arguments
        # @return [Result] action result
        def execute(name, args)
          started_at = monotonic_now
          action = @registry.fetch(name)
          args = args.transform_keys(&:to_sym)
          errors = validate(action, args)

          return failure("invalid_args", { errors: errors }, started_at) unless errors.empty?

          fields = args.delete(:fields)
          output = action.new.call(**args)
          meta = { sources: action.sources, query_time_ms: elapsed(started_at) }

          if output.is_a?(Base::Output)
            meta.merge!(output.meta)
            output = output.rows
          end

          output = select_fields(output, fields_tree(fields)) if fields

          Result.new(success: true, data: output, meta: meta)
        rescue Errors::UnknownActionError => e
          failure(
            "unknown_action",
            { action: printable(e.message), available_actions: @registry.map(&:action_name) },
            started_at
          )
        rescue Errors::NotFoundError => e
          failure("not_found", { value: e.message }, started_at)
        rescue => e
          Karafka.monitor.instrument(
            "error.occurred",
            caller: self,
            error: e,
            action: name,
            type: "action.execute.error"
          )

          failure(
            "failed",
            { class: e.class.name, message: printable(e.message)[0, MAX_ERROR_MESSAGE_SIZE] },
            started_at
          )
        end

        # Checks the arguments with contracts. The errors go to the envelope as they are, so we do
        # not raise them as an error message string
        #
        # @param action [Class] action class
        # @param args [Hash{Symbol => Object}] action arguments
        # @return [Hash{Symbol => String}] errors per argument, empty when all are valid
        def validate(action, args)
          Contracts::Arguments.new(action.args, action.field_names).call(args).errors
        end

        # @param fields [String] comma-separated fields, with dots for nested ones
        # @return [Hash{String => Hash}] fields as a tree (`a.b,c` becomes `{ "a" => { "b" => {} },
        #   "c" => {} }`). An empty node means the whole value
        def fields_tree(fields)
          paths = fields.split(",").map { |path| path.strip.split(".") }

          # A field requested as a whole stays whole when its nested ones are requested as well
          paths.reject! { |path| path.size > 1 && paths.include?(path.first(1)) }

          paths.each_with_object({}) do |path, tree|
            path.reduce(tree) { |node, key| node[key] ||= {} }
          end
        end

        # @param output [Object] action output
        # @param tree [Hash{String => Hash}] fields to keep
        # @return [Object] output with only the requested fields
        def select_fields(output, tree)
          return output if tree.empty?

          case output
          when Array
            output.map { |item| select_fields(item, tree) }
          when Hash
            output.each_with_object({}) do |(key, value), selected|
              node = tree[key.to_s]

              selected[key] = select_fields(value, node) if node
            end
          else
            output
          end
        end

        # @param text [String] text that may hold bytes JSON does not accept
        # @return [String] valid UTF-8 with the invalid bytes replaced
        def printable(text)
          text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        end

        # @param error [String] error code
        # @param details [Hash] error details
        # @param started_at [Float] monotonic time when the execution started
        # @return [Result] failed result
        def failure(error, details, started_at)
          Result.new(
            success: false,
            error: error,
            details: details,
            meta: { query_time_ms: elapsed(started_at) }
          )
        end

        # @param started_at [Float] monotonic time when the execution started
        # @return [Integer] milliseconds since the start
        def elapsed(started_at)
          (monotonic_now - started_at).round
        end
      end
    end
  end
end
