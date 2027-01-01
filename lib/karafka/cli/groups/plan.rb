# frozen_string_literal: true

module Karafka
  class Cli
    class Groups < Cli::Base
      # Plans the alignment of the declarative groups configs and prints what changes are going to
      # be applied if `align` would be executed
      class Plan < Base
        # @return [Boolean] true if running align would change anything, false otherwise
        # @raise [Karafka::Errors::CommandValidationError] when the broker would not accept any of
        #   the changes, as align would fail on it
        def call
          groups = declarative_groups

          if groups.empty?
            puts "Karafka will #{yellow("not")} perform any actions. No declarative consumer groups or share groups exist."

            return false
          end

          changes = build_changes(groups)

          if changes.empty?
            puts "Karafka will #{yellow("not")} perform any actions. No changes needed."

            return false
          end

          invalid = find_invalid(changes)

          puts "Following consumer groups and share groups will have configuration changes:"
          puts

          changes.each do |group, group_changes|
            puts "  #{yellow("~")} #{label(group)}:"

            group_changes.each do |change|
              puts "    #{format_change(change)}"
            end

            puts
          end

          return true if invalid.empty?

          puts "Following consumer groups and share groups configuration is invalid and cannot be applied:"
          puts

          invalid.each do |group, message|
            puts "  #{red("!")} #{label(group)}:"
            puts "    #{message}"
            puts
          end

          raise Errors::CommandValidationError
        end

        private

        # @param change [Hash] group config change
        # @return [String] printable change
        def format_change(change)
          name = change.fetch(:name)
          from = change.fetch(:from)
          to = change.fetch(:to)

          if to.nil?
            "#{red("-")} #{name}: \"#{red(from)}\""
          elsif change.fetch(:set)
            "#{yellow("~")} #{name}: \"#{red(from)}\" #{grey("=>")} \"#{green(to)}\""
          else
            "#{green("+")} #{name}: \"#{grey(from)}\" #{grey("=>")} \"#{green(to)}\""
          end
        end
      end
    end
  end
end
