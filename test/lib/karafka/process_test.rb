# frozen_string_literal: true

describe_current do
  let(:process) { described_class.new }

  # Signal.trap is replaced: a real SIGINT/SIGTERM handler would catch signals meant for the
  # test runner.
  let(:real_trap) { Signal.method(:trap) }
  let(:handlers) { {} }
  let(:trapped) { [] }
  # Handlers Signal.trap gives back as the ones it replaced, per signal
  let(:previous_handlers) { {} }

  before do
    real_trap
    trapped_signals = trapped
    new_handlers = handlers
    old_handlers = previous_handlers

    replace_trap(
      lambda do |signal, &handler|
        trapped_signals << signal
        new_handlers[signal] = handler
        old_handlers[signal]
      end
    )
  end

  after { replace_trap(real_trap) }

  # Mocha does not pass the block of a call on. Removing the method first avoids the method
  # redefinition warning
  def replace_trap(implementation)
    Signal.singleton_class.remove_method(:trap)
    Signal.define_singleton_method(:trap, implementation)
  end

  described_class::HANDLED_SIGNALS.each do |signal|
    describe "on_#{signal.to_s.downcase}" do
      it "runs the assigned callback when the signal is delivered" do
        queue = Queue.new
        process.public_send(:"on_#{signal.to_s.downcase}") { queue << signal }
        process.supervise
        handlers.fetch(signal).call

        assert_equal signal, queue.pop(timeout: 5)
      end
    end
  end

  describe "#supervise" do
    before do
      described_class::HANDLED_SIGNALS.each do |signal|
        process.public_send(:"on_#{signal.to_s.downcase}") { nil }
      end
    end

    it "traps every handled signal that has a callback" do
      process.supervise

      assert_equal described_class::HANDLED_SIGNALS, trapped
    end

    context "when a trapped signal arrives" do
      let(:events) { Queue.new }
      let(:listener) { ->(event) { events << event } }

      before do
        # Read before the threads start: `let` is not thread safe in Minitest
        events
        Karafka.monitor.subscribe("process.notice_signal", &listener)
      end

      after { Karafka.monitor.unsubscribe(listener) }

      it "runs the registered callbacks" do
        queue = Queue.new
        process.on_sigterm { queue << :ran }
        process.supervise
        handlers.fetch(:SIGTERM).call

        assert_equal :ran, queue.pop(timeout: 5)
      end

      it "instruments process.notice_signal with the signal and caller" do
        process.supervise
        handlers.fetch(:SIGTERM).call
        event = events.pop(timeout: 5)

        assert_equal :SIGTERM, event[:signal]
        assert_same process, event[:caller]
      end

      it "runs the handler that was installed before ours" do
        previous = Queue.new
        queue = Queue.new
        previous_handlers[:SIGTERM] = -> { previous << :called }
        process.on_sigterm { queue << :ran }
        process.supervise
        handlers.fetch(:SIGTERM).call

        # waiting for the callback keeps the trap thread inside this test
        assert_equal :ran, queue.pop(timeout: 5)
        assert_equal :called, previous.pop(timeout: 5)
      end
    end
  end

  # The real Signal.trap is what rejects signal names Ruby does not know and signals Ruby
  # cannot trap, so this test puts it back.
  describe "#supervise with a real Signal.trap" do
    # Signal.trap has no getter: installing a placeholder returns the handler that was in
    # place, so `after` can restore it.
    let(:saved_handlers) do
      described_class::HANDLED_SIGNALS.to_h do |signal|
        [signal, Signal.trap(signal.to_s) { nil }]
      end
    end

    before do
      replace_trap(real_trap)
      saved_handlers
      described_class::HANDLED_SIGNALS.each do |signal|
        process.public_send(:"on_#{signal.to_s.downcase}") { nil }
      end
    end

    after do
      saved_handlers.each { |signal, handler| Signal.trap(signal.to_s, handler) }
    end

    it "supervises every handled signal without raising" do
      process.supervise

      assert_same true, process.supervised?
    end
  end

  describe "#on_any_active" do
    context "when no callbacks registered" do
      it "expect not to bind to anything" do
        process.on_any_active { nil }
        process.supervise

        assert_empty trapped
      end
    end

    context "when callbacks were registered" do
      before { process.on_sigint { nil } }

      it "expect to bind to the active signal" do
        process.on_any_active { nil }
        process.supervise

        assert_equal [:SIGINT], trapped
      end
    end
  end

  describe "#supervised?" do
    context "when we did not install the trap hooks yet" do
      it { assert_same false, process.supervised? }
    end

    context "when we did install trap hooks" do
      before { process.supervise }

      it { assert_same true, process.supervised? }
    end
  end
end
