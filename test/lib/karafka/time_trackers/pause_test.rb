# frozen_string_literal: true

describe_current do
  let(:tracker) do
    described_class.new(
      timeout: timeout,
      max_timeout: max_timeout,
      exponential_backoff: exponential_backoff
    )
  end

  before do
    tracker.stubs(:monotonic_now).returns(*times.map { |time| time * 1_000 })
  end

  let(:times) { [0, 0] }

  context "when max timeout not defined and no exponential backoff" do
    let(:timeout) { 10 }
    let(:max_timeout) { nil }
    let(:exponential_backoff) { false }

    context "when pause tracker is created" do
      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused and incremented" do
      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout several times" do
      before do
        5.times do
          tracker.pause
          tracker.increment
          tracker.resume
        end
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 5, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout, resumed and reset" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
        tracker.reset
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when held over timeout" do
      let(:times) { [0.763, 1.764] }

      before { tracker.hold }

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
    end

    context "when expired and held" do
      before do
        tracker.pause
        tracker.expire
        tracker.hold
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
    end

    context "when held and paused over timeout" do
      let(:times) { [0.763, 0.764, 1.764] }

      before do
        tracker.hold
        tracker.pause
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 10, tracker.current_timeout }
    end
  end

  context "when max timeout defined and no exponential backoff" do
    let(:timeout) { 10 }
    let(:max_timeout) { 5 }
    let(:exponential_backoff) { false }

    context "when pause tracker is created" do
      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      # 1 ms of a difference
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 0.769] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 0.769] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout, resumed and reset" do
      let(:times) { [0.763, 0.769] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
        tracker.reset
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end

  context "when max timeout defined and exponential backoff" do
    let(:timeout) { 10 }
    let(:max_timeout) { 100 }
    let(:exponential_backoff) { true }

    context "when pause tracker is created" do
      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout, resumed and reset" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
        tracker.reset
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end

  context "when we define a custom manual pause time" do
    let(:timeout) { 5000 }
    let(:max_timeout) { 5000 }
    let(:exponential_backoff) { false }

    context "when pause tracker is created" do
      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause(1)
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused and manually expired" do
      before do
        tracker.pause(1_000)
        tracker.increment
        tracker.expire
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause(2)
        tracker.increment
      end

      it { refute_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause(1)
        tracker.increment
      end

      it { assert_predicate tracker, :expired? }
      it { assert_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause(1)
        tracker.increment
        tracker.resume
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout, resumed and reset" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause(1)
        tracker.increment
        tracker.resume
        tracker.reset
      end

      it { assert_predicate tracker, :expired? }
      it { refute_predicate tracker, :paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end
end
