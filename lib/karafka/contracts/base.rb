# frozen_string_literal: true

module Karafka
  module Contracts
    # Base contract for all Karafka contracts
    class Base < Karafka::Core::Contractable::Contract
      # @param data [Hash] data for validation
      # @param error_class [Class] error raised when the data is invalid
      # @param scope [Array<String>] nested scope if in use
      # @return [Boolean] true if all good
      # @raise [Errors::InvalidConfigurationError] invalid configuration error, or `error_class`
      def validate!(data, error_class = Errors::InvalidConfigurationError, scope: [])
        super
      end
    end
  end
end
