# frozen_string_literal: true

RSpec.describe_current do
  subject(:process) { described_class.new }

  # Signal.trap is stubbed: a real SIGINT/SIGTERM handler would catch signals meant for the
  # test runner.
  let(:handlers) { {} }
  # Handlers Signal.trap gives back as the ones it replaced, per signal
  let(:previous_handlers) { {} }

  before do
    allow(Signal).to receive(:trap) do |signal, &handler|
      handlers[signal] = handler
      previous_handlers[signal]
    end
  end

  described_class::HANDLED_SIGNALS.each do |signal|
    describe "on_#{signal.to_s.downcase}" do
      it "runs the assigned callback when the signal is delivered" do
        queue = Queue.new
        process.public_send(:"on_#{signal.to_s.downcase}") { queue << signal }
        process.supervise
        handlers.fetch(signal).call
        expect(queue.pop(timeout: 5)).to eq(signal)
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

      described_class::HANDLED_SIGNALS.each do |signal|
        expect(Signal).to have_received(:trap).with(signal)
      end
    end

    context "when a trapped signal arrives" do
      let(:events) { Queue.new }
      let(:listener) { ->(event) { events << event } }

      before { Karafka.monitor.subscribe("process.notice_signal", &listener) }

      after { Karafka.monitor.unsubscribe(listener) }

      it "runs the registered callbacks" do
        queue = Queue.new
        process.on_sigterm { queue << :ran }
        process.supervise
        handlers.fetch(:SIGTERM).call
        expect(queue.pop(timeout: 5)).to eq(:ran)
      end

      it "instruments process.notice_signal with the signal and caller" do
        process.supervise
        handlers.fetch(:SIGTERM).call
        event = events.pop(timeout: 5)
        expect(event[:signal]).to eq(:SIGTERM)
        expect(event[:caller]).to be(process)
      end

      it "runs the handler that was installed before ours" do
        previous = Queue.new
        queue = Queue.new
        previous_handlers[:SIGTERM] = -> { previous << :called }
        process.on_sigterm { queue << :ran }
        process.supervise
        handlers.fetch(:SIGTERM).call
        # waiting for the callback keeps the trap thread inside this example
        expect(queue.pop(timeout: 5)).to eq(:ran)
        expect(previous.pop(timeout: 5)).to eq(:called)
      end
    end
  end

  # The real Signal.trap is what rejects signal names Ruby does not know and signals Ruby
  # cannot trap, so this example bypasses the stub the rest of the file uses.
  describe "#supervise with a real Signal.trap" do
    # Signal.trap has no getter: installing a placeholder returns the handler that was in
    # place, so `after` can restore it.
    let(:saved_handlers) do
      described_class::HANDLED_SIGNALS.to_h do |signal|
        [signal, Signal.trap(signal.to_s) { nil }]
      end
    end

    before do
      allow(Signal).to receive(:trap).and_call_original
      saved_handlers
      described_class::HANDLED_SIGNALS.each do |signal|
        process.public_send(:"on_#{signal.to_s.downcase}") { nil }
      end
    end

    after do
      saved_handlers.each { |signal, handler| Signal.trap(signal.to_s, handler) }
    end

    it "supervises every handled signal without raising" do
      expect { process.supervise }.not_to raise_error
      expect(process.supervised?).to be(true)
    end
  end

  describe "#on_any_active" do
    context "when no callbacks registered" do
      it "expect not to bind to anything" do
        process.on_any_active { nil }
        process.supervise
        expect(Signal).not_to have_received(:trap)
      end
    end

    context "when callbacks were registered" do
      before { process.on_sigint { nil } }

      it "expect to bind to the active signal" do
        process.on_any_active { nil }
        process.supervise
        expect(Signal).to have_received(:trap).once.with(:SIGINT)
      end
    end
  end

  describe "#supervised?" do
    context "when we did not install the trap hooks yet" do
      it { expect(process.supervised?).to be(false) }
    end

    context "when we did install trap hooks" do
      before { process.supervise }

      it { expect(process.supervised?).to be(true) }
    end
  end
end
