# frozen_string_literal: true

module Karafka
  class Cli
    class Groups < Cli::Base
      # Declarative groups CLI sub-help
      class Help < Base
        # Displays help information for all available groups management commands
        def call
          help_text = <<~HELP
            Karafka groups commands:
              align        # Aligns configs of all declarative consumer and share groups
              help         # Describes available groups management commands
              plan         # Plans groups configs alignment and prints changes to be applied

            Options:
              --detailed-exitcode  # Provides detailed exit codes (0=no changes, 1=error, 2=changes applied)
              --delete-undeclared  # Deletes group configs set on the cluster that are not declared

            Examples:
              karafka groups plan --detailed-exitcode
              karafka groups align
              karafka groups align --delete-undeclared

            Note: All admin operations run on the default cluster only. Group configs need Kafka 4.0+.
          HELP

          puts help_text

          # We return false to indicate with exit code 0 that no changes were applied
          false
        end
      end
    end
  end
end
