# frozen_string_literal: true

require "karafka/instrumentation/vendors/kubernetes/base_listener"

module Karafka
  module Instrumentation
    module Vendors
      module Kubernetes
        # Kubernetes HTTP listener that does not only reply when process is not fully hanging, but
        # also allows to define max time of processing and looping.
        #
        # Processes like Karafka server can hang while still being reachable. For example, in case
        # something would hang inside of the user code, Karafka could stop polling and no new
        # data would be processed, but process itself would still be active. This listener allows
        # for defining of a ttl that gets bumped on each poll loop and before and after processing
        # of a given messages batch.
        #
        # It can also flag a subscription group whose listener keeps looping while its client has
        # stopped emitting statistics, which indicates a frozen librdkafka main thread.
        #
        # @note This listener will bind itself only when Karafka will actually attempt to start
        #   and moves from initializing to running. Before that, the TCP server will NOT be active.
        #   This is done on purpose to mitigate a case where users would subscribe this listener
        #   in `karafka.rb` without checking the recommendations of conditional assignment.
        #
        # @note In case of usage within an embedding with Puma, you need to select different port
        #   then the one used by Puma itself.
        #
        # @note Please use `Kubernetes::SwarmLivenessListener` when operating in the swarm mode
        class LivenessListener < BaseListener
          # Default time in ms after which we consider consumption hanging (5 minutes)
          DEFAULT_CONSUMING_TTL = 5 * 60 * 1_000
          # Default max time in ms between polls before the process is considered dead (5 minutes)
          DEFAULT_POLLING_TTL = 5 * 60 * 1_000
          # Multiplier applied to max.poll.interval.ms when deriving the default stability_ttl.
          # 2x gives headroom above the slowest legitimate rebalance phase (cooperative
          # `wait-unassign-to-complete` can approach max.poll.interval.ms).
          STABILITY_TTL_MAX_POLL_MULTIPLIER = 2

          private_constant(
            :DEFAULT_CONSUMING_TTL,
            :DEFAULT_POLLING_TTL,
            :STABILITY_TTL_MAX_POLL_MULTIPLIER
          )

          # @param hostname [String, nil] hostname or nil to bind on all
          # @param port [Integer] TCP port on which we want to run our HTTP status server
          # @param consuming_ttl [Integer] time in ms after which we consider consumption hanging.
          #   It allows us to define max consumption time after which k8s should consider given
          #   process as hanging
          # @param polling_ttl [Integer] max time in ms for polling. If polling (any) does not
          #   happen that often, process should be considered dead.
          # @param stability_ttl [Integer, nil] max time in ms a subscription group can remain in
          #   the same tracked non-"steady" librdkafka `cgrp.join_state` (e.g. `wait-join`,
          #   `wait-assign-call`, `wait-sync`) before the process is considered unhealthy. When nil
          #   (default), it is derived lazily on first health evaluation as the maximum
          #   `max.poll.interval.ms` across all active subscription groups, multiplied by 2,
          #   which keeps the threshold safe relative to the user's actual poll intervals rather
          #   than a fixed constant. Per subscription group overrides of `max.poll.interval.ms`
          #   set via the routing DSL are respected - the largest value wins. When no subscription
          #   groups are available (routes not drawn), the root `Karafka::App.config.kafka` value
          #   is used instead (with librdkafka's default applied). `wait-metadata`
          #   and `init` are
          #   excluded from tracking and additionally clear any stale prior tracking for the
          #   subscription group: `wait-metadata` appears in normal scenarios (auto-create waits,
          #   unmatched pattern subscriptions, and as the group leader's post-JoinGroup state while
          #   fetching cluster metadata to compute the partition assignment); `init` indicates a
          #   client reset. Both states are covered by `polling_ttl` for genuine freezes.
          #   The timer resets on every join_state transition between tracked states because any
          #   change indicates the join protocol is still progressing; only a consumer frozen in
          #   the same non-steady state continuously triggers the alarm. A consumer cycling
          #   rapidly between non-steady states (e.g. wait-join -> wait-sync -> wait-join) will
          #   not trip this check - it only catches consumers frozen in a single join state.
          #   Requires `statistics.interval.ms` to be configured in the Kafka client settings;
          #   without it `statistics.emitted` never fires, tracking hashes remain empty, and this
          #   check has no effect (no misreporting).
          # @param statistics_ttl [Integer, false, nil] time in ms after which a subscription
          #   group whose listener keeps looping but whose client has not emitted statistics is
          #   considered unhealthy. A frozen librdkafka main thread stops statistics while the
          #   listener keeps polling and a client reset cannot recover it, so only a process
          #   restart helps and liveness must fail. `false` (default) or `nil` disable this check.
          #   Any other value must be a positive Integer of ms; anything else (e.g. `0`, a
          #   negative number, `true` or a String) raises
          #   `Karafka::Errors::InvalidConfigurationError` at construction, because such a value
          #   would make the check always trip or crash the probe thread.
          #   Requires `statistics.interval.ms` to be set in the Kafka client settings; a TTL of
          #   3-5x that interval is recommended. The TTL should also exceed `internal.tick_interval`
          #   (5000 ms by default): during a blocking `wait`, `events_poll` (and with it the
          #   statistics delivery) runs only once per `tick_interval`, so the first fetch loop
          #   tick after a long wait can come more than the TTL after the last statistics and
          #   briefly trip the check until the next `batch_poll` serves them. A user callback
          #   that blocks `events_poll` for longer than this TTL also trips it.
          # @param client_read_timeout [Integer] time in ms we wait for a client to send the request
          #   line before we close its connection
          def initialize(
            hostname: nil,
            port: 3000,
            consuming_ttl: DEFAULT_CONSUMING_TTL,
            polling_ttl: DEFAULT_POLLING_TTL,
            stability_ttl: nil,
            statistics_ttl: false,
            client_read_timeout: DEFAULT_CLIENT_READ_TIMEOUT
          )
            # If this is set to a symbol, it indicates unrecoverable error like fencing
            # While fencing can be partial (for one of the SGs), we still should consider this
            # as an undesired state for the whole process because it halts processing in a
            # non-recoverable manner forever
            @unrecoverable = false
            @polling_ttl = polling_ttl
            @consuming_ttl = consuming_ttl
            # When nil, resolved lazily via #stability_ttl on first health evaluation because
            # the default derives from the routing subscription groups, which may not be drawn
            # yet when the listener is constructed in karafka.rb
            @stability_ttl = stability_ttl
            # When false or nil, the statistics staleness check is off and the tracking hashes
            # below stay empty. Validate eagerly: 0 or a negative value would trip the check on
            # every tick that follows statistics (Kubernetes would restart the pod in a loop)
            # and a non-numeric value (e.g. `true` or a String from ENV) would raise inside the
            # probe thread on every request, so a bad value must fail at construction instead
            unless statistics_ttl == false || statistics_ttl.nil? ||
                (statistics_ttl.is_a?(Integer) && statistics_ttl.positive?)
              raise(
                Errors::InvalidConfigurationError,
                "statistics_ttl must be false, nil or a positive Integer of milliseconds, " \
                "got #{statistics_ttl.inspect}"
              )
            end
            @statistics_ttl = statistics_ttl
            @mutex = Mutex.new
            @pollings = {}
            @consumptions = {}
            # Maps subscription_group_id => last observed cgrp.join_state string.
            # Used to detect state changes so the stuck timer resets on any transition.
            # Both hashes are only populated by on_statistics_emitted, which requires
            # statistics.interval.ms to be set. Without it they remain empty and the
            # stability flag in evaluate_ttl_flags is always false - no misreporting.
            @join_states = {}
            # Maps subscription_group_id => monotonic_now when the current non-steady state began.
            @instabilities = {}
            # Maps subscription_group_id => monotonic_now of its last statistics.emitted and of
            # its last fetch loop tick. Populated only when statistics_ttl is set.
            @statistics = {}
            @fetch_loops = {}
            super(hostname: hostname, port: port, client_read_timeout: client_read_timeout)
          end

          # @param _event [Karafka::Core::Monitoring::Event]
          def on_app_running(_event)
            start
          end

          # Stop the http server when we stop the process
          # @param _event [Karafka::Core::Monitoring::Event]
          def on_app_stopped(_event)
            stop
          end

          # Tick on each fetch
          # @param event [Karafka::Core::Monitoring::Event]
          def on_connection_listener_fetch_loop(event)
            if @statistics_ttl
              mark_ticks(event[:subscription_group])
            else
              mark_ticks
            end
          end

          # Track when each subscription group's consumer enters or leaves a non-steady join state.
          # A prolonged non-steady state (e.g., wait-join, or wait-sync caused by a broker stuck in
          # CompletingRebalance) is reported as unhealthy.
          #
          # `steady`, `init`, and `wait-metadata` all clear any stale tracking for the subscription
          # group rather than skip the event. Clearing on `wait-metadata` matters because the
          # state legitimately appears mid-join (leader fetching cluster metadata to compute
          # assignment), during auto-create waits, and on unmatched pattern subscriptions - if we
          # only `return` from these the previous non-steady timer keeps running and eventually
          # trips a false positive. Clearing on `init` covers client resets / subscription-group
          # removal. Genuine freezes in these states are covered by `polling_ttl`.
          #
          # The stuck timer resets on every transition between tracked states because any change
          # indicates the join protocol is still progressing. Only a consumer frozen in the same
          # non-steady state continuously for stability_ttl is flagged. A consumer cycling
          # rapidly between non-steady states (e.g. wait-join -> wait-sync -> wait-join) will not
          # trip this alarm - only a frozen-in-one-state consumer is caught.
          # @param event [Karafka::Core::Monitoring::Event]
          def on_statistics_emitted(event)
            # Statistics prove the librdkafka main thread is alive even when they carry no cgrp
            mark_statistics(event[:subscription_group_id])

            cgrp = event[:statistics]&.dig("cgrp")
            return unless cgrp

            sg_id = event[:subscription_group_id]
            join_state = cgrp["join_state"]
            return unless join_state

            synchronize do
              if join_state == "steady" || join_state == "init" || join_state == "wait-metadata"
                @instabilities.delete(sg_id)
                @join_states.delete(sg_id)
              elsif @join_states[sg_id] != join_state
                @join_states[sg_id] = join_state
                @instabilities[sg_id] = monotonic_now
              end
            end
          end

          # Clear statistics staleness tracking for a subscription group whose client was reset.
          # The reset closes the client, so until the restarted one emits fresh statistics there
          # is nothing this check should judge.
          # @param event [Karafka::Core::Monitoring::Event]
          def on_client_reset(event)
            clear_statistics_tracking(event[:subscription_group])
          end

          {
            consume: :consumed,
            revoke: :revoked,
            shutting_down: :shutdown,
            tick: :ticked
          }.each do |before, after|
            class_eval <<~RUBY, __FILE__, __LINE__ + 1
              # Tick on starting work
              # @param _event [Karafka::Core::Monitoring::Event]
              def on_consumer_#{before}(_event)
                mark_consumption_tick
              end

              # Tick on finished work
              # @param _event [Karafka::Core::Monitoring::Event]
              def on_consumer_#{after}(_event)
                clear_consumption_tick
              end
            RUBY
          end

          # @param event [Karafka::Core::Monitoring::Event]
          def on_error_occurred(event)
            clear_consumption_tick
            clear_polling_tick

            error = event[:error]

            # We are only interested in the rdkafka errors
            return unless error.is_a?(Rdkafka::RdkafkaError)
            # When any of those occurs, it means something went wrong in a way that cannot be
            # recovered. In such cases we should report that the consumer process is not healthy.
            return unless error.fatal?

            @unrecoverable = error.code
          end

          # Deregister the polling tracker for given listener
          # @param _event [Karafka::Core::Monitoring::Event]
          def on_connection_listener_stopping(_event)
            # We are interested in disabling tracking for given listener only if it was requested
            # when karafka was running. If we would always clear, it would not catch the shutdown
            # polling requirements. The "running" listener shutdown operations happen only when
            # the manager requests it for downscaling.
            return if Karafka::App.done?

            clear_polling_tick
          end

          # Deregister the polling tracker for given listener
          # @param _event [Karafka::Core::Monitoring::Event]
          def on_connection_listener_stopped(_event)
            return if Karafka::App.done?

            clear_polling_tick
          end

          # Clear instability and statistics tracking for a subscription group whose listener
          # finished its fetch loop (dynamic downscale or shutdown). This event fires after the
          # listener's client has already been stopped, so no further statistics can move the
          # join_state back to steady and no late statistics callback can re-create the entry.
          # Without this cleanup a lingering non-steady entry (e.g. a downscale mid-rebalance)
          # would guarantee a false positive once stability_ttl elapses. Statistics tracking is
          # cleared for the same reason: with the listener gone, no new fetch loop tick can pair
          # with the last statistics. Genuine shutdown freezes remain covered by polling_ttl.
          # @param event [Karafka::Core::Monitoring::Event]
          def on_connection_listener_after_fetch_loop(event)
            clear_instability_tracking(event[:subscription_group])
            clear_statistics_tracking(event[:subscription_group])
          end

          # Did we exceed any of the ttls
          # @return [Boolean] true if all TTLs are within bounds and no unrecoverable error
          # @note When called from inside `status_body`, reuses the cached snapshot so the
          #   per-request HTTP response stays internally consistent. When called standalone,
          #   takes its own snapshot.
          def healthy?
            return false if @unrecoverable

            flags = @evaluation_snapshot || evaluate_ttl_flags
            !flags[:polling] && !flags[:consuming] && !flags[:stability] && !flags[:statistics]
          end

          private

          # Single-snapshot evaluation of all TTL flags under one lock. Used by both
          # `healthy?` and `status_body` so the HTTP status code (derived from healthy?) and the
          # error details in the response body are always derived from the same atomic snapshot.
          # @return [Hash{Symbol => Boolean}] flags for polling, consuming, stability and
          #   statistics
          def evaluate_ttl_flags
            time = monotonic_now
            synchronize do
              {
                polling: @pollings.values.any? { |tick| (time - tick) > @polling_ttl },
                consuming: @consumptions.values.any? { |tick| (time - tick) > @consuming_ttl },
                stability: @instabilities.values.any? { |start| (time - start) > stability_ttl },
                statistics: statistics_ttl_exceeded?
              }
            end
          end

          # @return [Integer] effective stability ttl in ms. Resolved lazily (instead of in
          #   `#initialize`) because the default derives from the routing subscription groups,
          #   which may not be drawn yet when the listener is constructed in karafka.rb. By the
          #   time health is evaluated, routing is final.
          def stability_ttl
            @stability_ttl ||= default_stability_ttl
          end

          # @return [Integer] default stability_ttl derived from the configured
          #   max.poll.interval.ms, multiplied by 2 for headroom above the slowest legitimate
          #   rebalance phase. Uses the maximum value across all active subscription groups
          #   (their kafka configs already have librdkafka defaults injected), so per
          #   subscription group overrides set via the routing DSL are respected. Share groups do
          #   not rebalance, so only consumer groups are taken into account. Falls back to the
          #   root kafka config when no consumer group subscription groups are available.
          def default_stability_ttl
            max_poll_interval = Karafka::App
              .subscription_groups
              .values
              .flatten
              .select { |sg| sg.group.consumer_group? }
              .map { |sg| sg.kafka.fetch(:"max.poll.interval.ms") }
              .max

            max_poll_interval ||= begin
              # DefaultsInjector#consumer_group mutates a kafka config hash to ensure
              # max.poll.interval.ms is set (using the same librdkafka default Karafka injects
              # per subscription group). We dup so we don't mutate the global config.
              kafka_config = Karafka::App.config.kafka.dup
              Karafka::Setup::DefaultsInjector.consumer_group(kafka_config)
              kafka_config.fetch(:"max.poll.interval.ms")
            end

            max_poll_interval * STABILITY_TTL_MAX_POLL_MULTIPLIER
          end

          # Removes join_state tracking for the given subscription group. Used when its listener
          # stops, since no further statistics events will arrive to move the state back to
          # steady.
          # @param subscription_group [Karafka::Routing::SubscriptionGroup, nil] subscription
          #   group from the event payload (nil-safe for events emitted without one)
          def clear_instability_tracking(subscription_group)
            return unless subscription_group

            sg_id = subscription_group.id

            synchronize do
              @instabilities.delete(sg_id)
              @join_states.delete(sg_id)
            end
          end

          # Records the time of the last statistics emission for the given subscription group.
          # @param subscription_group_id [String] id from the statistics event payload
          def mark_statistics(subscription_group_id)
            return unless @statistics_ttl

            synchronize do
              @statistics[subscription_group_id] = monotonic_now
            end
          end

          # Removes statistics staleness tracking for the given subscription group. Used when its
          # client resets or its listener stops: until fresh statistics arrive for it again,
          # there is nothing this check should judge.
          # @param subscription_group [Karafka::Routing::SubscriptionGroup, nil] subscription
          #   group from the event payload. Nil-tolerant to match the sibling
          #   #clear_instability_tracking, whose pre-existing spec feeds after_fetch_loop
          #   events without one
          def clear_statistics_tracking(subscription_group)
            return unless subscription_group

            sg_id = subscription_group.id

            synchronize do
              @statistics.delete(sg_id)
              @fetch_loops.delete(sg_id)
            end
          end

          # @return [Boolean] true when a tracked subscription group kept ticking its fetch loop
          #   for longer than the statistics TTL without new statistics. Must be called while
          #   holding the lock.
          def statistics_ttl_exceeded?
            return false unless @statistics_ttl

            @statistics.any? do |sg_id, emitted_at|
              loop_at = @fetch_loops[sg_id]
              loop_at && (loop_at - emitted_at) > @statistics_ttl
            end
          end

          # Wraps the logic with a mutex
          def synchronize(&)
            @mutex.synchronize(&)
          end

          # @return [Integer] object id of the current fiber
          # @note We use fiber object id instead of thread object id to ensure fiber-safety.
          #   Multiple fibers can run on the same thread, and using thread id would cause them
          #   to overwrite each other's timestamps.
          def fiber_id
            Fiber.current.object_id
          end

          # Update the polling tick time for current fiber. When a subscription group is given,
          # also record its fetch loop tick under the same lock and with the same time, so one
          # loop iteration costs one lock and one clock read for both trackers.
          # @param subscription_group [Karafka::Routing::SubscriptionGroup, nil] subscription
          #   group from the fetch loop event payload. Only the off path calls without one, to
          #   record the polling tick alone
          def mark_ticks(subscription_group = nil)
            synchronize do
              now = monotonic_now
              @pollings[fiber_id] = now
              @fetch_loops[subscription_group.id] = now if subscription_group
            end
          end

          # Clear current fiber polling time tracker
          def clear_polling_tick
            synchronize do
              @pollings.delete(fiber_id)
            end
          end

          # Update the processing tick time
          def mark_consumption_tick
            synchronize do
              @consumptions[fiber_id] = monotonic_now
            end
          end

          # Clear current fiber consumption time tracker
          def clear_consumption_tick
            synchronize do
              @consumptions.delete(fiber_id)
            end
          end

          # @return [Hash] response body status. Takes a single locked snapshot of all TTL
          #   flags and caches it for the duration of this call so that `super` (which calls
          #   `healthy?` to populate the status field) and the merged `errors` hash see the same
          #   values. Avoids the previous pattern of taking the lock six times per response, where
          #   state could change between acquisitions and leave the status field disagreeing with
          #   the errors hash. The base envelope (timestamp, port, process_id, ...) still comes
          #   from `super` so any future field added to `BaseListener#status_body` is preserved.
          def status_body
            @evaluation_snapshot = evaluate_ttl_flags

            super.merge!(
              errors: {
                polling_ttl_exceeded: @evaluation_snapshot[:polling],
                consumption_ttl_exceeded: @evaluation_snapshot[:consuming],
                stability_ttl_exceeded: @evaluation_snapshot[:stability],
                statistics_ttl_exceeded: @evaluation_snapshot[:statistics],
                unrecoverable: @unrecoverable
              }
            )
          ensure
            @evaluation_snapshot = nil
          end
        end
      end
    end
  end
end
