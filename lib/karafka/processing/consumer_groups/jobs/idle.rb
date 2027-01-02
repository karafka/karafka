# frozen_string_literal: true

module Karafka
  module Processing
    module ConsumerGroups
      module Jobs
        # Type of job that we may use to run some extra handling that happens without the user
        # related lifecycle event like consumption, revocation, etc.
        class Idle < ::Karafka::Processing::Jobs::Base
          self.action = :idle

          # @param executor [Karafka::Processing::ConsumerGroups::Executor] executor that is
          #   supposed to run a given job on an active consumer
          # @return [Idle]
          def initialize(executor)
            @executor = executor
            @called = false
            super()
          end

          # Runs code prior to scheduling this idle job
          def before_schedule
            executor.before_schedule_idle
          end

          # Runs the house-keeping also when user code prevented `#call`. Without it the partition
          # would not go back to the messages that the filters removed and they would be lost
          def wrap(&)
            super
          ensure
            call unless @called
          end

          # Run the idle work via the executor
          def call
            @called = true
            executor.idle
          end
        end
      end
    end
  end
end
