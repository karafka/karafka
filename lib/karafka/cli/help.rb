# frozen_string_literal: true

module Karafka
  class Cli
    # Prints info with list of commands available
    class Help < Base
      desc "Describes available commands"

      class << self
        # Help prints the command list and takes no options. We skip option parsing so that
        # `karafka -h` and `karafka --help` print the list instead of OptionParser printing its
        # own usage and exiting.
        def parse_options
          {}
        end
      end

      # Print available commands
      def call
        # Find the longest command for alignment purposes
        max_command_length = self.class.commands.map { |command| command.name.size }.max

        puts "Karafka commands:"

        # Print each command formatted with its description
        self.class.commands.each do |command|
          puts "  #{command.name.ljust(max_command_length)}    # #{command.desc}"
        end
      end
    end
  end
end
