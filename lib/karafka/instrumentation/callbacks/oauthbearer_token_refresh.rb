# frozen_string_literal: true

module Karafka
  module Instrumentation
    module Callbacks
      # Callback that is triggered when oauth token needs to be refreshed.
      class OauthbearerTokenRefresh
        include Helpers::ConfigImporter.new(
          monitor: %i[monitor]
        )

        # @param bearer [Rdkafka::Consumer, Rdkafka::Admin] given rdkafka instance. It is needed as
        #   we need to have a reference to call `#oauthbearer_set_token` or
        #   `#oauthbearer_set_token_failure` upon the event.
        def initialize(bearer)
          @bearer = bearer
        end

        # @param _rd_config [Rdkafka::Config]
        # @param bearer_name [String] name of the bearer for which we refresh
        def call(_rd_config, bearer_name)
          return unless @bearer.name == bearer_name

          monitor.instrument(
            "oauthbearer.token_refresh",
            bearer: @bearer,
            caller: self
          )
        rescue => e
          monitor.instrument(
            "error.occurred",
            caller: self,
            type: "callbacks.oauthbearer_token_refresh.error",
            error: e
          )

          # librdkafka will not request another token until the current refresh is resolved, so
          # report the failure and it asks again in about 10 seconds instead of never asking
          # again. It rejects an empty reason, hence the error class fallback. A failure reported
          # after the listener already set a token keeps that token: librdkafka only schedules a
          # new refresh. Errors here (e.g. a closing client) must not bubble up: this runs from
          # the rdkafka thread.
          begin
            reason = e.message.to_s
            @bearer.oauthbearer_set_token_failure(reason.empty? ? e.class.name : reason)
          rescue
            nil
          end
        end
      end
    end
  end
end
