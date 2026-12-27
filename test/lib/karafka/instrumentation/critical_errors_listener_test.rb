# frozen_string_literal: true

describe_current do
  let(:listener) { described_class.instance }

  let(:event) { { error: error } }
  let(:error) { SystemExit.new }
  let(:stops) { [] }
  let(:thread_name) { Thread.current.name }

  before do
    thread_name

    Karafka::Server.stubs(:stop).with { |*args| stops << args }
    Karafka::App.stubs(
      stopping?: false,
      stopped?: false,
      terminated?: false
    )

    # Run the shutdown thread block in place so the tests are deterministic and no thread
    # outlives the stubs
    Thread.stubs(:new).yields

    # The listener is a one-shot singleton - re-arm it so tests are independent
    listener.on_app_running(nil)
  end

  # The shutdown block names the thread it runs in, which is this one with the stubbed
  # `Thread.new`
  after { Thread.current.name = thread_name }

  context "when the error is process-critical" do
    it "expect to initiate a graceful shutdown" do
      listener.on_error_occurred(event)

      refute_empty stops
    end
  end

  context "when the error is a regular error" do
    let(:error) { StandardError.new }

    it "expect not to initiate a shutdown" do
      listener.on_error_occurred(event)

      assert_empty stops
    end
  end

  context "when the error is a non-critical non-StandardError" do
    let(:error) { NotImplementedError.new }

    it "expect not to initiate a shutdown" do
      listener.on_error_occurred(event)

      assert_empty stops
    end
  end

  context "when shutdown is already in motion" do
    before { Karafka::App.stubs(:stopping?).returns(true) }

    it "expect not to initiate another stop" do
      listener.on_error_occurred(event)

      assert_empty stops
    end
  end

  context "when the app is quieting" do
    # Quiet states park the process but do not stop it - a critical error there must still
    # escalate, which is why the guard does not use the broader `App.done?`
    before { Karafka::App.stubs(quieting?: true, quiet?: true) }

    it "expect to still initiate a graceful shutdown" do
      listener.on_error_occurred(event)

      refute_empty stops
    end
  end

  context "when a user-defined class is configured as critical" do
    let(:custom_error_class) { Class.new(StandardError) }
    let(:error) { custom_error_class.new }

    before { listener.stubs(:critical_errors).returns([custom_error_class]) }

    it "expect to initiate a graceful shutdown" do
      listener.on_error_occurred(event)

      refute_empty stops
    end
  end

  context "when spawning the shutdown thread itself fails" do
    let(:fatals) { [] }

    before { Thread.stubs(:new).raises(ThreadError) }

    it "expect not to let the error escape into the reporting flow" do
      listener.on_error_occurred(event)
    end

    it "expect to leave a best-effort fatal trace" do
      Karafka.logger.stubs(:fatal).with { |*args| fatals << args }

      listener.on_error_occurred(event)

      refute_empty fatals
    end
  end

  context "when critical errors are reported multiple times" do
    it "expect to initiate the stop exactly once" do
      listener.on_error_occurred(event)
      listener.on_error_occurred(event)

      assert_equal 1, stops.size
    end
  end

  context "when the app restarts in-process after an initiated stop" do
    it "expect to re-arm and escalate again" do
      listener.on_error_occurred(event)
      listener.on_app_running(nil)
      listener.on_error_occurred(event)

      assert_equal 2, stops.size
    end
  end
end
