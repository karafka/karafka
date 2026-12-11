# frozen_string_literal: true

describe_current do
  let(:tracker) { described_class.new(1_000) }

  let(:times) { [1, 1.002] }

  before do
    tracker.stubs(:monotonic_now).returns(*times.map { |time| time * 1_000 })
  end

  context "when we still have time after 2 ms and it is first attempt" do
    before do
      tracker.start
      tracker.checkpoint
    end

    it { refute_predicate tracker, :exceeded? }
    it { assert_predicate tracker, :retryable? }
    # Compensate for slow CI
    it { assert_in_delta 997, tracker.remaining, 50 }
    it { assert_equal 1, tracker.attempts }

    context "when needing to backoff" do
      it "expect to sleep for the backoff interval" do
        tracker.expects(:sleep).with(0.1)
        tracker.backoff
      end
    end
  end

  context "when we no longer have time after first attempt" do
    let(:times) { [1, 2] }

    before do
      tracker.start
      tracker.checkpoint
    end

    it { assert_predicate tracker, :exceeded? }
    it { assert_predicate tracker, :retryable? }
    it { assert_in_delta(-1, tracker.remaining, 1) }
    it { assert_equal 1, tracker.attempts }

    context "when needing to backoff" do
      it "expect to sleep for the backoff interval" do
        tracker.expects(:sleep).with(0.1)
        tracker.backoff
      end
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

    it { refute_predicate tracker, :exceeded? }
    it { refute_predicate tracker, :retryable? }
    it { assert_in_delta 250, tracker.remaining, 50 }
    it { assert_equal 3, tracker.attempts }

    context "when needing to backoff" do
      it "expect to sleep for the backoff interval" do
        tracker.expects(:sleep).with(0.3)
        tracker.backoff
      end
    end
  end

  context "when we do not have enough time to backoff" do
    let(:times) { [1, 1.995] }

    before do
      tracker.start
      tracker.checkpoint
    end

    it { refute_predicate tracker, :exceeded? }
    it { assert_predicate tracker, :retryable? }
    it { assert_in_delta 5, tracker.remaining, 4 }
    it { assert_equal 1, tracker.attempts }

    context "when needing to backoff" do
      it "expect to sleep for the backoff interval" do
        tracker.expects(:sleep).with(0.1)
        tracker.backoff
      end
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

    it { refute_predicate tracker, :exceeded? }
    it { refute_predicate tracker, :retryable? }
    it { assert_in_delta 105, tracker.remaining, 4 }
    it { assert_equal 2, tracker.attempts }
  end
end
