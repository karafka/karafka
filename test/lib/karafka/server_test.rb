# frozen_string_literal: true

describe_current do
  let(:server_class) { described_class }

  let(:process) { Karafka::App.config.internal.process }
  let(:status) { Karafka::App.config.internal.status }
  let(:runner) { Karafka::Runner.new }
  let(:runner_calls) { [] }
  let(:producer_closes) { [] }
  let(:consumer_group) { build(:routing_consumer_group) }
  let(:app_states) { { stopped?: true, terminated?: true } }
  let(:original_listeners) { described_class.listeners }
  let(:original_workers) { described_class.workers }
  let(:original_jobs_queue) { described_class.jobs_queue }

  before do
    original_listeners
    original_workers
    original_jobs_queue
    runner

    Karafka::App.stubs(
      run!: nil,
      subscription_groups: { consumer_group => [] },
      **app_states
    )

    # Do not close the real producer as we use it in specs
    Karafka::App.producer.stubs(:close).with { |*args| producer_closes << args }
    Karafka::Runner.stubs(:new).returns(runner)
    runner.stubs(:call).with { |*args| runner_calls << args }

    jobs_queue = Karafka::Processing::ConsumerGroups::JobsQueue.new

    described_class.listeners = Karafka::Connection::ListenersBatch.new(jobs_queue)
    described_class.workers = stub(
      stopped?: true,
      alive: [],
      terminate: nil
    ).responds_like_instance_of(Karafka::Processing::WorkersPool)
  end

  after do
    described_class.listeners = original_listeners
    described_class.workers = original_workers
    described_class.jobs_queue = original_jobs_queue
    # `run` registers its callbacks on the process that all tests share
    process.clear
    status.reset!
    status.initialized!
  end

  describe "#run" do
    let(:supervisions) { [] }
    let(:stops) { [] }

    before { process.stubs(:supervise).with { |*args| supervisions << args } }

    it "expect to start supervision" do
      server_class.run

      assert_equal 1, supervisions.size
    end

    context "when we want to run in supervision" do
      it "runs in supervision, start consuming" do
        process.expects(:on_sigint)
        process.expects(:on_sigquit)
        process.expects(:on_sigterm)

        server_class.run

        assert_equal 1, runner_calls.size
      end
    end

    context "when sigint is received" do
      before do
        process.stubs(:on_sigquit)
        process.stubs(:on_sigterm)
        described_class.stubs(:stop).with { |*args| stops << args }
      end

      it "defines a proper action for sigint" do
        process.expects(:on_sigint).yields

        server_class.run

        assert_equal 1, stops.size
      end
    end

    context "when sigquit is received" do
      before do
        process.stubs(:on_sigint)
        process.stubs(:on_sigterm)
        described_class.stubs(:stop).with { |*args| stops << args }
      end

      it "defines a proper action for sigquit" do
        process.expects(:on_sigquit).yields

        server_class.run

        assert_equal 1, stops.size
      end
    end

    context "when sigterm is received" do
      before do
        process.stubs(:on_sigint)
        process.stubs(:on_sigquit)
        described_class.stubs(:stop).with { |*args| stops << args }
      end

      it "defines a proper action for sigterm" do
        process.expects(:on_sigterm).yields

        server_class.run

        assert_equal 1, stops.size
      end
    end

    context "when server cli options are not valid" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:topics, "na")
      end

      it "expect to raise proper exception" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) { server_class.run }
      end
    end
  end

  describe "#start" do
    before { server_class.start }

    it "expect to run" do
      assert_equal 1, runner_calls.size
    end
  end

  describe "#stop" do
    let(:original_shutdown_timeout) { Karafka::App.config.shutdown_timeout }
    let(:original_forceful_flush_timeout) { Karafka::App.config.internal.forceful_flush_timeout }
    let(:forceful_flush_timeout) { original_forceful_flush_timeout }
    let(:app_stops) { [] }
    let(:sleeps) { [] }
    let(:exits) { [] }

    before do
      original_shutdown_timeout
      original_forceful_flush_timeout
      status.run!
      Karafka::App.config.shutdown_timeout = timeout_ms
      # `shutdown_timeout` is memoized on the class via ConfigImporter, so we clear it to ensure
      # each test reads the freshly assigned config value regardless of run order.
      described_class.instance_variable_set(:@shutdown_timeout, nil)
      Karafka::App.config.internal.forceful_flush_timeout = forceful_flush_timeout
      described_class.instance_variable_set(:@forceful_flush_timeout, nil)
      process.stubs(:supervised?).returns(supervised)
      described_class.stubs(:sleep).with { |*args| sleeps << args }
    end

    after do
      Karafka::App.config.shutdown_timeout = original_shutdown_timeout
      described_class.instance_variable_set(:@shutdown_timeout, nil)
      Karafka::App.config.internal.forceful_flush_timeout = original_forceful_flush_timeout
      described_class.instance_variable_set(:@forceful_flush_timeout, nil)
    end

    let(:supervised) { true }

    context "when shutdown time is more then 1" do
      let(:timeout_s) { 15 }
      let(:timeout_ms) { timeout_s * 1_000 }
      let(:logger) { Karafka::Instrumentation::Logger.new }
      let(:stdout_flush) { -> {} }
      let(:stderr_flush) { -> {} }
      let(:exited_at) { [] }
      # Logger and streams flushes and the exit, in the order in which they happened
      let(:forceful_steps) { [] }

      let(:app_states) { { stopped?: false, terminated?: false } }

      before do
        # Read before the threads start: `let` is not thread safe in Minitest
        [forceful_steps, stdout_flush, stderr_flush]
        Karafka::App.stubs(:stop!).with { |*args| app_stops << args }.returns(true)
        Karafka.stubs(:logger).returns(logger)
        logger.stubs(:flush).with { forceful_steps << :logger }

        Kernel.stubs(:exit!).with do |*args|
          exited_at << Process.clock_gettime(Process::CLOCK_MONOTONIC)
          forceful_steps << :exit
          exits << args
        end

        $stdout.stubs(:flush).with do
          forceful_steps << :stdout
          stdout_flush.call
          true
        end

        $stderr.stubs(:flush).with do
          forceful_steps << :stderr
          stderr_flush.call
          true
        end
      end

      context "when there are no active threads (all shutdown ok)" do
        before { server_class.stop }

        it "expect stop without exit or sleep" do
          assert_equal 1, app_stops.size
          assert_empty sleeps
          assert_empty exits
        end
      end

      context "when there are active consuming threads (consuming does not want to stop)" do
        let(:active_thread) do
          stub(
            alive?: false,
            stopped?: true,
            terminate: true,
            shutdown: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end
        let(:started_at) { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

        before do
          described_class.listeners = stub(
            active: [active_thread],
            all?: false,
            select: [active_thread],
            each: nil
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)
          started_at
          server_class.stop
        end

        it "expect stop and exit with sleep" do
          assert_equal 1, app_stops.size
          assert_equal [[0.1]] * (timeout_s * 10), sleeps
          assert_equal [[2]], exits
        end

        it "expect to flush the logger, stdout and stderr before the exit" do
          assert_equal %i[logger stdout stderr exit], forceful_steps
          assert_equal [[2]], exits
        end

        context "when stdout cannot be flushed" do
          let(:stdout_flush) { -> { raise Errno::EPIPE } }

          it "expect to flush stderr and exit" do
            assert_equal 1, forceful_steps.count(:logger)
            assert_equal 1, forceful_steps.count(:stderr)
            assert_equal [[2]], exits
          end
        end

        context "when stderr has no flush" do
          let(:stderr_flush) { -> { raise NoMethodError } }

          it "expect to exit" do
            assert_equal [[2]], exits
          end
        end

        context "when stdout stalls" do
          let(:stall) { Queue.new }
          let(:flush_threads) { [] }
          let(:stdout_flush) do
            # Read before the threads start: `let` is not thread safe in Minitest
            threads = flush_threads
            queue = stall

            lambda do
              threads << Thread.current
              queue.pop(timeout: 5)
            end
          end

          # The released thread still flushes stderr, which the next test may already stub
          after do
            stall << nil
            flush_threads.each { |thread| thread.join(5) }
          end

          it "expect to exit without waiting for the flush to finish" do
            assert_equal 1, forceful_steps.count(:logger)
            assert_equal 1, exited_at.size
            assert_operator exited_at.first - started_at, :<, 3
          end

          context "with a custom forceful flush timeout" do
            let(:forceful_flush_timeout) { 100 }

            it "expect to wait for the flush no longer than the configured time" do
              assert_equal 1, exited_at.size
              assert_operator exited_at.first - started_at, :<, 0.8
            end
          end
        end

        context "with a custom logger" do
          let(:logger) { Logger.new(StringIO.new) }

          it "expect not to flush the custom logger" do
            assert_equal 0, forceful_steps.count(:logger)
            assert_equal [[2]], exits
          end
        end
      end

      context "when there are active consuming threads but not supervised" do
        let(:supervised) { false }
        let(:active_thread) do
          stub(
            stopped?: false,
            terminate: true,
            shutdown: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          described_class.listeners = stub(
            active: [active_thread],
            all?: false,
            select: [active_thread],
            each: nil
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)

          server_class.stop
        end

        it "expect stop and exit with sleep" do
          assert_equal 1, app_stops.size
          assert_equal [[0.1]] * (timeout_s * 10), sleeps
          assert_empty exits
        end
      end

      context "when a terminated listener thread is still in a call on its client" do
        let(:alive) { [true] }
        let(:joins) { [] }
        let(:shutdown_while_alive) { [] }
        let(:listener) do
          stub(
            id: "listener-1",
            subscription_group: build(:routing_subscription_group),
            stopped?: false,
            terminate: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          thread_alive = alive
          listener.define_singleton_method(:alive?) { thread_alive.first }
          listener.stubs(:join).with do |timeout|
            joins << timeout
            alive[0] = false
            true
          end
          listener.stubs(:shutdown).with { shutdown_while_alive << alive.first }

          batch = stub(
            active: [listener],
            all?: false,
            select: [listener]
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)
          batch.stubs(:each).yields(listener)

          described_class.listeners = batch
          server_class.stop
        end

        it "expect to wait for its thread to end before shutting down its client" do
          assert_equal 1, joins.size
          assert_includes 0..2.5, joins.first
          assert_equal [false], shutdown_while_alive
        end
      end

      context "when a terminated listener thread does not end in time" do
        let(:events) { [] }
        let(:shutdowns) { [] }
        let(:listener) do
          stub(
            id: "listener-1",
            subscription_group: build(:routing_subscription_group),
            alive?: true,
            join: nil,
            stopped?: false,
            terminate: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          listener.stubs(:shutdown).with { |*args| shutdowns << args }

          batch = stub(
            active: [listener],
            all?: false,
            select: [listener]
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)
          batch.stubs(:each).yields(listener)

          Karafka.monitor.subscribe("connection.listener.shutdown.skipped") do |event|
            events << event.payload
          end

          described_class.listeners = batch
          server_class.stop
        end

        it "expect not to shut down its client from another thread and to report it" do
          assert_empty shutdowns
          assert_equal(
            [
              {
                caller: server_class,
                listener: listener,
                subscription_group: listener.subscription_group
              }
            ],
            events
          )
        end
      end

      context "when a subscriber of the skipped listener report fails" do
        let(:alive_shutdowns) { [] }
        let(:ended_shutdowns) { [] }
        let(:alive_listener) do
          stub(
            id: "listener-1",
            subscription_group: build(:routing_subscription_group),
            alive?: true,
            join: nil,
            stopped?: false,
            terminate: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        let(:ended_listener) do
          stub(
            alive?: false,
            stopped?: false,
            terminate: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          alive_listener.stubs(:shutdown).with { |*args| alive_shutdowns << args }
          ended_listener.stubs(:shutdown).with { |*args| ended_shutdowns << args }

          listeners = [alive_listener, ended_listener]
          batch = stub(
            active: listeners,
            all?: false,
            select: listeners
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)
          batch.stubs(:each).multiple_yields(*listeners)

          Karafka.monitor.subscribe("connection.listener.shutdown.skipped") { raise StandardError }

          described_class.listeners = batch
          server_class.stop
        end

        it "expect to still shut down the listener whose thread has ended" do
          assert_empty alive_shutdowns
          assert_equal 1, ended_shutdowns.size
        end
      end

      context "when there are active processing workers (processing does not want to stop)" do
        let(:active_thread) do
          stub(
            alive?: true,
            stopped?: false,
            terminate: true,
            join: true,
            shutdown: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          described_class.workers = stub(
            stopped?: false,
            alive: [active_thread],
            terminate: nil
          ).responds_like_instance_of(Karafka::Processing::WorkersPool)
          server_class.stop
        end

        it "expect stop and exit with sleep" do
          assert_equal 1, app_stops.size
          assert_equal [[0.1]] * (timeout_s * 10), sleeps
          assert_equal [[2]], exits
        end
      end
    end

    context "when shutdown time is below 1000ms (sub-second grace)" do
      let(:timeout_ms) { 500 }
      let(:app_states) { { stopped?: false, terminated?: false } }

      before do
        Karafka::App.stubs(:stop!).with { |*args| app_stops << args }.returns(true)
        Kernel.stubs(:exit!).with { |*args| exits << args }
      end

      context "when there are active consuming threads (consuming does not want to stop)" do
        let(:active_thread) do
          stub(
            stopped?: true,
            terminate: true,
            shutdown: true,
            active?: true
          ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
        end

        before do
          described_class.listeners = stub(
            active: [active_thread],
            all?: false,
            select: [active_thread],
            each: nil
          ).responds_like_instance_of(Karafka::Connection::ListenersBatch)
          server_class.stop
        end

        # Regression: integer division `500 / 1_000` used to floor to 0, giving the supervision
        # loop zero iterations and skipping the grace period entirely (immediate forceful kill).
        # With float math, 500ms / 0.1s supervision sleep must run 5 grace checks.
        it "expect to still grant a grace period instead of collapsing to zero iterations" do
          assert_equal 1, app_stops.size
          assert_equal [[0.1]] * 5, sleeps
          assert_equal [[2]], exits
        end
      end
    end

    context "when another stop runs between the check and the transition of the first one" do
      let(:timeout_ms) { 1_000 }
      let(:nested_stops) { [] }
      let(:app_states) { { stopped?: false, terminated?: false } }

      before do
        nested = nested_stops
        server = server_class

        status.define_singleton_method(:stop!) do
          if nested.empty?
            nested << true
            server.stop
          end

          super()
        end

        server_class.stop
      end

      after { status.singleton_class.remove_method(:stop!) }

      it "expect to run the stop sequence only once" do
        assert_equal [true], nested_stops
        assert_equal 1, producer_closes.size
      end
    end

    %w[app.stopping app.stopped].each do |event|
      context "when stop is called from an #{event} subscriber" do
        let(:timeout_ms) { 1_000 }
        let(:nested_results) { [] }
        let(:listener) { ->(_) { nested_results << server_class.stop } }
        let(:app_states) { {} }

        before do
          Karafka.monitor.subscribe(event, &listener)
          server_class.stop
        end

        it "expect to return without running the stop sequence again" do
          assert_equal [nil], nested_results
          assert_equal 1, producer_closes.size
        end
      end
    end
  end

  describe "#quiet" do
    let(:quiets) { [] }

    before do
      Karafka::App.public_send(new_status)
      Karafka::App.stubs(:quiet!).with { |*args| quiets << args }
    end

    context "when stopping" do
      let(:new_status) { :stop! }
      let(:app_states) { { stopped?: false, terminated?: true } }

      it do
        described_class.quiet

        assert_equal 1, quiets.size
      end
    end

    context "when running" do
      let(:new_status) { :run! }
      let(:app_states) do
        { quieting?: false, stopped?: false, stopping?: false, terminated?: true }
      end

      it do
        described_class.quiet

        assert_equal 1, quiets.size
      end
    end

    context "when stopped" do
      let(:new_status) { :stopped! }

      it do
        described_class.quiet

        assert_equal 1, quiets.size
      end
    end
  end
end
