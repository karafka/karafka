# frozen_string_literal: true

describe_current do
  let(:status_manager) { described_class.new }

  let(:initial_status) { :pending }

  describe "initial state" do
    it { assert_same true, status_manager.pending? }
    it { assert_same false, status_manager.starting? }
    it { assert_same false, status_manager.running? }
    it { assert_same false, status_manager.quieting? }
    it { assert_same false, status_manager.quiet? }
    it { assert_same false, status_manager.stopping? }
    it { assert_same false, status_manager.stopped? }
    it { assert_same false, status_manager.active? }
  end

  Karafka::Connection::Status::STATES.each do |state, transition|
    # This is a separate case tested out below
    next if state == :stopping

    describe "##{transition}" do
      context "when transitioning to #{state}" do
        before { status_manager.public_send(transition) }

        it { assert_same true, status_manager.public_send("#{state}?") }
      end
    end
  end

  describe "#stop!" do
    context "when in pending state" do
      before do
        status_manager.pending!
        status_manager.stop!
      end

      it { assert_same true, status_manager.stopped? }
      it { assert_same false, status_manager.active? }
    end

    context "when in running state" do
      before do
        status_manager.running!
        status_manager.stop!
      end

      it { assert_same true, status_manager.stopping? }
      it { assert_same true, status_manager.active? }
    end

    context "when already stopped" do
      before do
        status_manager.stopped!
        status_manager.stop!
      end

      it { assert_same true, status_manager.stopped? }
      it { assert_same false, status_manager.active? }
    end
  end

  describe "#active?" do
    context "when status is pending or stopped" do
      it "returns false" do
        status_manager.pending!

        assert_same false, status_manager.active?

        status_manager.stopped!

        assert_same false, status_manager.active?
      end
    end

    context "when status is neither pending nor stopped" do
      it "returns true" do
        status_manager.start!

        assert_same true, status_manager.active?

        status_manager.running!

        assert_same true, status_manager.active?
      end
    end
  end

  describe "#reset!" do
    context "when trying to reset from active" do
      before { status_manager.running! }

      it "expect not to change" do
        before = status_manager.running?
        status_manager.reset!

        assert_equal before, status_manager.running?
      end
    end

    context "when trying to reset from stopped" do
      before { status_manager.stopped! }

      it "expect to change" do
        assert_same false, status_manager.pending?

        status_manager.reset!

        assert_same true, status_manager.pending?
      end
    end
  end
end
