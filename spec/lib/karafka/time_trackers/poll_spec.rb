# frozen_string_literal: true

RSpec.describe_current do
  subject(:tracker) { described_class.new(1_000) }

  let(:times) { [1, 1.002] }

  before do
    allow(tracker).to receive(:monotonic_now).and_return(*times.map { |time| time * 1_000 })
  end

  context "when time passed since the start and there was no checkpoint yet" do
    let(:times) { [1, 1.3] }

    before { tracker.start }

    it { expect(tracker.elapsed).to be_within(1).of(300) }

    it "expect not to take it from the remaining time" do
      tracker.elapsed
      expect(tracker.remaining).to eq(1_000)
    end
  end

  context "when we still have time after 2 ms and it is first attempt" do
    before do
      tracker.start
      tracker.checkpoint
    end

    it { expect(tracker.exceeded?).to be(false) }
    it { expect(tracker.retryable?).to be(true) }
    # Compensate for slow CI
    it { expect(tracker.remaining).to be_within(50).of(997) }
    it { expect(tracker.attempts).to eq(1) }

    context "when needing to backoff" do
      before do
        allow(tracker).to receive(:sleep)
        tracker.backoff
      end

      it { expect(tracker).to have_received(:sleep).with(0.1) }
    end
  end

  context "when we no longer have time after first attempt" do
    let(:times) { [1, 2] }

    before do
      tracker.start
      tracker.checkpoint
    end

    it { expect(tracker.exceeded?).to be(true) }
    it { expect(tracker.retryable?).to be(true) }
    it { expect(tracker.remaining).to be_within(1).of(-1) }
    it { expect(tracker.attempts).to eq(1) }

    context "when needing to backoff" do
      before do
        allow(tracker).to receive(:sleep)
        tracker.backoff
      end

      it { expect(tracker).to have_received(:sleep).with(0.1) }
    end
  end

  context "when we have several attempts each within time range but exceeding retry" do
    let(:times) { [1, 1.25, 1.5, 1.75, 2.0, 2.25] }

    before do
      3.times do
        tracker.start
        tracker.checkpoint
      end
    end

    it { expect(tracker.exceeded?).to be(false) }
    it { expect(tracker.retryable?).to be(false) }
    it { expect(tracker.remaining).to be_within(50).of(250) }
    it { expect(tracker.attempts).to eq(3) }

    context "when needing to backoff" do
      before do
        allow(tracker).to receive(:sleep)
        tracker.backoff
      end

      it { expect(tracker).to have_received(:sleep).with(0.3) }
    end
  end

  context "when we do not have enough time to backoff" do
    let(:times) { [1, 1.995] }

    before do
      tracker.start
      tracker.checkpoint
    end

    it { expect(tracker.exceeded?).to be(false) }
    it { expect(tracker.retryable?).to be(true) }
    it { expect(tracker.remaining).to be_within(4).of(5) }
    it { expect(tracker.attempts).to eq(1) }

    context "when needing to backoff" do
      before do
        allow(tracker).to receive(:sleep)
        tracker.backoff
      end

      it { expect(tracker).to have_received(:sleep).with(0.1) }
    end
  end

  context "when we do not have enough time to backoff on the second attempt" do
    let(:times) { [1, 1.5, 1.5, 1.895] }

    before do
      2.times do
        tracker.start
        tracker.checkpoint
      end
    end

    it { expect(tracker.exceeded?).to be(false) }
    it { expect(tracker.retryable?).to be(false) }
    it { expect(tracker.remaining).to be_within(4).of(105) }
    it { expect(tracker.attempts).to eq(2) }
  end
end
