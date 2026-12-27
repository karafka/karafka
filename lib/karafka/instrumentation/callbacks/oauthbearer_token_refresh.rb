# frozen_string_literal: true

module Karafka
  module Instrumentation
    module Callbacks
      # Callback that is triggered when oauth token needs to be refreshed.
      class OauthbearerTokenRefresh
        include Helpers::ConfigImporter.new(
          monitor: %i[monitor],
          logger: %i[logger]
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
          # again. The reason is the error class: librdkafka refuses empty strings and strings
          # with a NUL byte, and the published event already carries the message. A failure
          # reported after the listener already set a token keeps that token but schedules a
          # new refresh and reports an authentication error, repeating while the listener keeps
          # raising.

          # karafka-rdkafka 0.32.3 close holds the lock this call needs while it joins this
          # thread, so reporting to a closing client would hang the shutdown; such a client
          # needs no new token anyway. karafka-rdkafka 0.32.4 joins before it takes the lock,
          # so there the call is only pointless.
          return if @bearer.closed?

          # An error from reporting the failure is published too. If that publish fails, the
          # logger is the last resort, and an error from it must not bubble up either: it would
          # unwind out of the native poll call.
          begin
            @bearer.oauthbearer_set_token_failure(e.class.to_s)
          rescue => report_error
            begin
              monitor.instrument(
                "error.occurred",
                caller: self,
                type: "callbacks.oauthbearer_set_token_failure.error",
                error: report_error
              )
            rescue => publish_error
              # The logger is the last resort: publishing the report error failed. Log both,
              # because the report error is the one that stopped the token refreshes. A
              # failing logger has nothing left to report to, so its error stays here.
              begin
                logger.error(
                  "Could not publish the error from reporting the OAUTHBEARER token refresh " \
                  "failure (#{publish_error.class}: #{publish_error.message}); reporting the " \
                  "failure to librdkafka failed with " \
                  "(#{report_error.class}: #{report_error.message})"
                )
              rescue
                nil
              end
            end
          end
        end
      end
    end
  end
end
