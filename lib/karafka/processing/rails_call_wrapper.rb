# frozen_string_literal: true

module Karafka
  module Processing
    # Selects the Rails executor or reloader for each job at call time, based on the current
    # value of `consumer_persistence`.
    #
    # The Railtie assigns it when the Karafka setup has not finished when its `after_initialize`
    # hook runs. Hooks run in registration order and the Railtie hook registers before the app
    # initializers load, so an app finishing its setup in an `after_initialize` block of an
    # initializer sets `consumer_persistence` only after that hook. Picking the Rails object in
    # the hook would then use the default value of the flag and never reload code.
    class RailsCallWrapper
      # @param executor [Object] Rails application executor to use when `consumer_persistence`
      #   is on
      # @param reloader [Object] Rails application reloader to use when it is off
      def initialize(executor, reloader)
        @executor = executor
        @reloader = reloader
      end

      # Wraps the given block with the executor or the reloader, following the current value of
      # `consumer_persistence`.
      def wrap(&)
        wrapper = Karafka::App.config.consumer_persistence ? @executor : @reloader
        wrapper.wrap(&)
      end
    end
  end
end
