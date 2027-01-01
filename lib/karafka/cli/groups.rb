# frozen_string_literal: true

module Karafka
  class Cli
    # CLI actions related to the declarative consumer groups and share groups configs management
    class Groups < Base
      desc "Allows for the declarative groups configs management"

      option(
        :detailed_exitcode,
        "Exists with 0 when no changes, 1 when error and 2 when changes present or applied",
        TrueClass,
        %w[
          --detailed_exitcode
        ]
      )

      option(
        :delete_undeclared,
        "Deletes group configs set on the cluster that are not declared",
        TrueClass,
        %w[
          --delete_undeclared
        ]
      )

      # We exit with 0 if no changes happened
      NO_CHANGES_EXIT_CODE = 0

      # When any changes happened (or could happen) we return 2 because 1 is default when Ruby
      # crashes
      CHANGES_EXIT_CODE = 2

      # Used when there was an error during execution.
      ERROR_EXIT_CODE = 1

      private_constant :NO_CHANGES_EXIT_CODE, :CHANGES_EXIT_CODE, :ERROR_EXIT_CODE

      # @param action [String] action we want to take
      def call(action = "help")
        detailed_exit_code = options.fetch(:detailed_exitcode, false)

        command = case action
        when "plan"
          Groups::Plan
        when "align"
          Groups::Align
        when "help"
          Groups::Help
        else
          raise Errors::UnrecognizedCommandError, "Unrecognized groups action: #{action}"
        end

        changes = command.new(
          delete_undeclared: options.fetch(:delete_undeclared, false)
        ).call

        return unless detailed_exit_code

        changes ? exit(CHANGES_EXIT_CODE) : exit(NO_CHANGES_EXIT_CODE)
      rescue Errors::CommandValidationError
        exit(ERROR_EXIT_CODE)
      end
    end
  end
end
