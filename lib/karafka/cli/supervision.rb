# frozen_string_literal: true

module Karafka
  class Cli
    # Runs Karafka Admin operations of CLI commands and maps their failures for proper exit code
    # status handling
    module Supervision
      include Helpers::Colorize

      private

      # Used to run Karafka Admin commands that talk with Kafka and that can fail due to broker
      # errors and other issues. We catch errors and provide nicer printed output prior to
      # re-raising the mapped error for proper exit code status handling
      #
      # @param operation_message [String] message that we use to print that it is going to run
      #   and if case if failed with a failure indication.
      def supervised(operation_message)
        puts "#{operation_message}..."

        yield
      rescue Rdkafka::RdkafkaError => e
        raise_failed(operation_message, e)
      end

      # Prints a failed operation with its error and raises the mapped error for proper exit
      # code status handling
      #
      # @param operation_message [String] message of the operation that failed
      # @param error [Rdkafka::RdkafkaError] error that failed it
      # @raise [Karafka::Errors::CommandValidationError] always
      def raise_failed(operation_message, error)
        puts "#{operation_message} #{red("failed")}:"
        puts error

        raise Errors::CommandValidationError, cause: error
      end
    end
  end
end
