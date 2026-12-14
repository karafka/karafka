# frozen_string_literal: true

module Karafka
  class Cli
    class Groups < Cli::Base
      # Aligns configs of all the declarative groups (consumer groups and share groups) based on
      # their declarations.
      #
      # Group configs set on the cluster that are not declared are kept, unless deleting them is
      # requested.
      #
      # Keep in mind, this is NOT transactional. Kafka config changes are not transactional so
      # it is highly recommended to test it before running in prod.
      class Align < Base
        # @return [Boolean] true if there were any changes applied, otherwise false
        # @raise [Karafka::Errors::CommandValidationError] when the broker would not accept any of
        #   the changes. Nothing is applied then.
        def call
          groups = declarative_groups

          if groups.empty?
            puts "#{yellow("Skipping")} because no declarative consumer groups or share groups exist."

            return false
          end

          changes = build_changes(groups)

          ensure_valid!(changes)

          if changes.empty?
            puts "#{yellow("Skipping")} because there are no configurations to align."

            return false
          end

          changes.each do |group, group_changes|
            supervised("Updating #{label(group)} configuration") do
              Admin::Configs.alter(build_resource(group, group_changes))
            end

            puts "#{green("Updated")} #{label(group)} configuration."
          end

          true
        end

        private

        # Fails when the broker would not accept the changes of any group, so nothing is applied
        #
        # @param changes [Hash{Karafka::Declaratives::Group => Array<Hash>}] groups changes
        # @raise [Karafka::Errors::CommandValidationError] when any change is invalid
        def ensure_valid!(changes)
          invalid = find_invalid(changes)

          return if invalid.empty?

          invalid.each do |group, message|
            puts "#{red("Failed")} because #{label(group)} has invalid configuration: #{message}"
          end

          raise Errors::CommandValidationError
        end
      end
    end
  end
end
