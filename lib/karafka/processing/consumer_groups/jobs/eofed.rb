# frozen_string_literal: true

module Karafka
  module Processing
    module ConsumerGroups
      # Consumer-group-specific job types
      module Jobs
        # Job that runs the eofed operation when we receive eof without messages alongside.
        class Eofed < ::Karafka::Processing::Jobs::Base
          self.action = :eofed

          # @param executor [Karafka::Processing::ConsumerGroups::Executor] executor that is
          #   supposed to run the job
          # @return [Eofed]
          def initialize(executor)
            @executor = executor
            @called = false
            super()
          end

          # Runs code prior to scheduling this eofed job
          def before_schedule
            executor.before_schedule_eofed
          end

          # Releases the job also when user code prevented `#call`. Otherwise the count would stay
          # above zero, the partition would look active and `#tick` would never run again
          def wrap(&)
            super
          ensure
            release unless @called
          end

          # Runs the eofed job via an executor.
          def call
            @called = true
            executor.eofed
          end

          private

          # Releases the job in the coordinator
          def release
            executor.coordinator.decrement(:eofed)
          end
        end
      end
    end
  end
end
