# frozen_string_literal: true

describe_current do
  let(:status_manager) { described_class.new }

  let(:status) { :initializing }

  before { status_manager.instance_variable_set(:@status, status) }

  context "when we start with a default state" do
    it { assert_same false, status_manager.initialized? }
    it { assert_same false, status_manager.running? }
    it { assert_same false, status_manager.stopping? }
    it { assert_same false, status_manager.stopped? }
    it { assert_same true, status_manager.initializing? }
    it { assert_equal "initializing", status_manager.to_s }
    it { assert_same false, status_manager.quieting? }
    it { assert_same false, status_manager.quiet? }
    it { assert_same false, status_manager.terminated? }
    it { assert_same false, status_manager.done? }
  end

  describe "running?" do
    context "when status is not set to running" do
      it { assert_same false, status_manager.running? }
    end

    context "when status is set to running" do
      let(:status) { :running }

      it { assert_same false, status_manager.initialized? }
      it { assert_equal "running", status_manager.to_s }
      it { assert_same true, status_manager.running? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "run!" do
    context "when we set it to run" do
      before { status_manager.run! }

      it { assert_same true, status_manager.running? }
      it { assert_equal "running", status_manager.to_s }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "supervise!" do
    context "when we set it to supervise" do
      before { status_manager.supervise! }

      it { assert_same true, status_manager.supervising? }
      it { assert_equal "supervising", status_manager.to_s }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.running? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "stopping?" do
    context "when status is not set to stopping" do
      before do
        status_manager.instance_variable_set(:@status, rand)
      end

      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end

    context "when status is set to stopping" do
      before do
        status_manager.instance_variable_set(:@status, :stopping)
      end

      it { assert_same false, status_manager.initialized? }
      it { assert_equal "stopping", status_manager.to_s }
      it { assert_same true, status_manager.stopping? }
      it { assert_same false, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same true, status_manager.done? }
    end
  end

  describe "stop!" do
    context "when we set it to stop" do
      before do
        status_manager.run!
        status_manager.stop!
      end

      it { assert_same false, status_manager.running? }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.initialized? }
      it { assert_same true, status_manager.stopping? }
      it { assert_same false, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same true, status_manager.done? }
    end
  end

  describe "transition result" do
    before { status_manager.run! }

    it { assert_same true, status_manager.stop! }

    context "when already in this state" do
      before { status_manager.stop! }

      it { assert_same false, status_manager.stop! }
    end

    context "when already in a later state" do
      before { status_manager.stopped! }

      it { assert_same false, status_manager.stop! }
    end
  end

  describe "stopped!" do
    context "when we set it to stopped" do
      before do
        status_manager.run!
        status_manager.stop!
        status_manager.stopped!
      end

      it { assert_same false, status_manager.running? }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.stopping? }
      it { assert_equal "stopped", status_manager.to_s }
      it { assert_same true, status_manager.stopped? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same true, status_manager.done? }
    end
  end

  describe "initializing?" do
    context "when status is not set to initializing" do
      it { assert_equal "initializing", status_manager.to_s }
      it { assert_same true, status_manager.initializing? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end

    context "when status is set to initializing" do
      let(:status) { :initializing }

      it { assert_equal "initializing", status_manager.to_s }
      it { assert_same true, status_manager.initializing? }
      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "initialize!" do
    context "when we set it to initialize" do
      before do
        status_manager.initialize!
      end

      it { assert_same false, status_manager.running? }
      it { assert_equal "initializing", status_manager.to_s }
      it { assert_same true, status_manager.initializing? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "initialized!" do
    context "when we set it to initialized" do
      before do
        status_manager.initialized!
      end

      it { assert_equal "initialized", status_manager.to_s }
      it { assert_same true, status_manager.initialized? }
      it { assert_same false, status_manager.running? }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "#reset!" do
    context "when we reset!" do
      before do
        status_manager.initialized!
        status_manager.reset!
      end

      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.running? }
      it { assert_equal "initializing", status_manager.to_s }
      it { assert_same true, status_manager.initializing? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same false, status_manager.done? }
    end
  end

  describe "#quiet!" do
    context "when we quiet!" do
      before do
        status_manager.reset!
        status_manager.quiet!
      end

      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.running? }
      it { assert_equal "quieting", status_manager.to_s }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same true, status_manager.quieting? }
      it { assert_same false, status_manager.quiet? }
      it { assert_same true, status_manager.done? }
    end
  end

  describe "#quieted!" do
    context "when we quieted!" do
      before do
        status_manager.reset!
        status_manager.quieted!
      end

      it { assert_same false, status_manager.initialized? }
      it { assert_same false, status_manager.running? }
      it { assert_equal "quiet", status_manager.to_s }
      it { assert_same false, status_manager.initializing? }
      it { assert_same false, status_manager.stopping? }
      it { assert_same false, status_manager.terminated? }
      it { assert_same false, status_manager.quieting? }
      it { assert_same true, status_manager.quiet? }
      it { assert_same true, status_manager.done? }
    end
  end
end
