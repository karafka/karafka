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
    module Cli
      # CLI entry-point for read-only actions. Prints one JSON envelope for every call, errors
      # included, and runs only `Read` actions.
      #
      # @example List available actions with their arguments schemas
      #   karafka query
      # @example Lags of a consumer group
      #   karafka query lags --group_id orders
      class Query < Karafka::Cli::Base
        desc "Runs read-only actions and prints their results as JSON"

        # Exit code when the action failed. 1 is what Ruby uses when it crashes
        FAILURE_EXIT_CODE = 1

        # Exit code when the action or its arguments are not valid
        INVALID_EXIT_CODE = 2

        # Exit code when the resource the action was asked about does not exist
        NOT_FOUND_EXIT_CODE = 3

        # Exit codes per result error
        EXIT_CODES = {
          "failed" => FAILURE_EXIT_CODE,
          "invalid_args" => INVALID_EXIT_CODE,
          "unknown_action" => INVALID_EXIT_CODE,
          "not_found" => NOT_FOUND_EXIT_CODE
        }.freeze

        # Arguments accepted when listing the actions
        CATALOG_ARGS = %w[help --json --help -h].freeze

        # Contract error keys matching command line parsing errors
        PARSE_ERRORS = {
          OptionParser::InvalidArgument => "format",
          OptionParser::MissingArgument => "missing"
        }.freeze

        private_constant(
          :CATALOG_ARGS,
          :PARSE_ERRORS,
          :FAILURE_EXIT_CODE,
          :INVALID_EXIT_CODE,
          :NOT_FOUND_EXIT_CODE,
          :EXIT_CODES
        )

        # Options depend on the action, so we parse them once we know it
        def initialize
          @options = {}
        end

        # @param action_name [String, nil] action to run. Lists available actions when not given
        def call(action_name = nil)
          result = with_logs_on_stderr do
            (action_name && action_name != "help") ? run(action_name) : catalog
          end

          $stdout.puts(JSON.generate(result.to_h))

          exit(EXIT_CODES.fetch(result.error)) unless result.success?
        end

        private

        # Points the process stdout at stderr while running, so logs (Karafka, librdkafka and
        # custom loggers) do not mix with the envelope
        def with_logs_on_stderr
          stdout = $stdout.dup
          $stdout.flush
          $stdout.reopen($stderr)

          yield
        ensure
          $stdout.flush
          $stdout.reopen(stdout)
          stdout.close
        end

        # @return [Actions::Result] available actions with their arguments schemas
        def catalog
          # Flags given before an action (`query --json lags`) would otherwise list the actions
          unexpected = ARGV[1..].to_a.find { |arg| !CATALOG_ARGS.include?(arg) }

          if unexpected
            return Actions::Result.new(
              success: false,
              error: "invalid_args",
              details: { errors: { argument_name(unexpected) => "needs an action before it" } },
              meta: {}
            )
          end

          Actions::Result.new(
            success: true,
            data: { actions: Actions.registry.map(&:to_h) },
            meta: {}
          )
        end

        # @param action_name [String] action to run
        # @return [Actions::Result] action result
        def run(action_name)
          runner = Actions::Runner.new(adapter: "cli")
          action = Actions.registry.find { |registered| registered.action_name == action_name }

          return runner.call(action_name) unless action

          args = parse_args(action)

          return Actions::Result.new(success: true, data: action.to_h, meta: {}) if args == :help

          runner.call(action_name, args)
        rescue OptionParser::ParseError => e
          Actions::Result.new(
            success: false,
            error: "invalid_args",
            details: { errors: parse_errors(e) },
            meta: {}
          )
        end

        # @param action [Class] action class
        # @return [Hash{Symbol => Object}, Symbol] action arguments from the command line or
        #   `:help` when the action details were requested
        def parse_args(action)
          args = {}
          help = false

          parser = OptionParser.new do |opts|
            action.args.each do |name, details|
              type = (details[:type] == :integer) ? Integer : String
              names = ["--#{name} VALUE", "--#{name.to_s.tr("_", "-")} VALUE"].uniq

              opts.on(*names, type, details[:description]) do |value|
                args[name] = value.is_a?(String) ? value.dup.force_encoding(Encoding::UTF_8) : value
              end
            end

            # Output is always JSON. Accepted so callers can be explicit about it
            opts.on("--json")
            # Replaces the default help printing, so the output stays JSON
            opts.on("-h", "--help") { help = true }
          end

          # `OptionParser` raises on invalid UTF-8 but takes any bytes as binary strings. This way
          # such values get to the arguments contract
          extra = parser.parse((ARGV[2..] || []).map(&:b))

          raise(OptionParser::NeedlessArgument, extra.first) unless extra.empty?

          help ? :help : args
        end

        # Builds errors in the same shape and with the same messages as the arguments contract
        #
        # @param error [OptionParser::ParseError] command line parsing error
        # @return [Hash{String => String}] error message per argument name
        def parse_errors(error)
          name = argument_name(error.args.first)
          key = PARSE_ERRORS.find { |klass, _| error.is_a?(klass) }&.last || "unknown"
          messages = Actions::Contracts::Arguments.config.error_messages

          { name => messages.fetch("#{name}_#{key}") { messages.fetch(key) } }
        end

        # @param arg [String] command line argument (like `--per-page` or `--per-page=abc`)
        # @return [String] argument name (like `per_page`)
        def argument_name(arg)
          name = arg.to_s.b.split("=", 2).first.to_s.sub(/\A-+/, "").tr("-", "_")

          name.force_encoding(Encoding::UTF_8).scrub
        end
      end
    end
  end
end
