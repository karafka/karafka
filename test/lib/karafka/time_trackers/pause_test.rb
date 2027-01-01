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
      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused and incremented" do
      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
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

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 5, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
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

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when held over timeout" do
      let(:times) { [0.763, 1.764] }

      before { tracker.hold }

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
    end

    context "when expired and held" do
      before do
        tracker.pause
        tracker.expire
        tracker.hold
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
    end

    context "when held and paused over timeout" do
      let(:times) { [0.763, 0.764, 1.764] }

      before do
        tracker.hold
        tracker.pause
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 10, tracker.current_timeout }
    end

    describe "#resume_started_at" do
      let(:yielded) { [] }

      it "expect not to yield when not paused" do
        tracker.resume_started_at(nil) { yielded << true }

        assert_empty yielded
      end

      context "when paused" do
        let(:times) { [0.763, 0.764] }

        before { tracker.pause }

        it "expect to resume and yield once for the same pause" do
          tracker.resume_started_at(tracker.started_at) { yielded << true }

          assert_equal [true], yielded
          assert_same false, tracker.paused?
          assert_same true, tracker.expired?
        end

        it "expect to stay paused and not to yield for a different one" do
          started_at = tracker.started_at
          tracker.hold
          tracker.resume_started_at(started_at) { yielded << true }

          assert_empty yielded
          assert_same true, tracker.paused?
        end
      end
    end

    describe "#resume_expired" do
      let(:yielded) { [] }

      context "when not paused" do
        it "expect not to yield" do
          tracker.resume_expired { yielded << true }

          assert_empty yielded
        end
      end

      context "when paused and not over timeout" do
        let(:times) { [0.763, 0.764] }

        before { tracker.pause }

        it "expect to stay paused and not to yield" do
          tracker.resume_expired { yielded << true }

          assert_empty yielded
          assert_same true, tracker.paused?
        end
      end

      context "when held" do
        before { tracker.hold }

        it "expect to stay paused and not to yield" do
          tracker.resume_expired { yielded << true }

          assert_empty yielded
          assert_same true, tracker.paused?
        end
      end

      context "when paused exactly for the timeout" do
        let(:times) { [0, 0.01] }

        before { tracker.pause }

        it "expect to resume and yield once" do
          tracker.resume_expired { yielded << true }

          assert_equal [true], yielded
          assert_same false, tracker.paused?
        end
      end

      context "when expired manually" do
        before do
          tracker.pause
          tracker.expire
        end

        it "expect to resume and yield once" do
          tracker.resume_expired { yielded << true }

          assert_equal [true], yielded
          assert_same false, tracker.paused?
        end
      end

      context "when the block raises" do
        before do
          tracker.pause
          tracker.expire
        end

        it "expect to be resumed and usable again" do
          assert_raises(StandardError) { tracker.resume_expired { raise StandardError } }

          assert_same false, tracker.paused?
        end
      end

      context "when another thread holds the tracker during the block" do
        let(:blocked) { [] }
        let(:holders) { [] }

        before do
          tracker.pause
          tracker.expire
        end

        it "expect the other thread to wait and its hold not to be lost" do
          tracker.resume_expired do
            holders << Thread.new { tracker.hold }
            blocked << holders.first.join(0.2).nil?
          end

          holders.each(&:join)

          assert_equal [true], blocked
          assert_same true, tracker.paused?
          assert_same false, tracker.expired?
        end
      end

      context "when another thread holds the tracker during the expiry check" do
        let(:holders) { [] }

        before do
          tracker.pause

          tracker.stubs(:monotonic_now).with do
            if holders.empty?
              holders << Thread.new { tracker.hold }
              holders.first.join(0.2)
            end

            true
          end.returns(1_000_000)
        end

        it "expect the hold not to be lost" do
          tracker.resume_expired { yielded << true }
          holders.each(&:join)

          assert_equal [true], yielded
          assert_same true, tracker.paused?
          assert_same false, tracker.expired?
        end
      end
    end
  end

  context "when max timeout defined and no exponential backoff" do
    let(:timeout) { 10 }
    let(:max_timeout) { 5 }
    let(:exponential_backoff) { false }

    context "when pause tracker is created" do
      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      # 1 ms of a difference
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 0.769] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 0.769] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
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

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end

  context "when max timeout defined and exponential backoff" do
    let(:timeout) { 10 }
    let(:max_timeout) { 100 }
    let(:exponential_backoff) { true }

    context "when pause tracker is created" do
      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause
        tracker.increment
        tracker.resume
      end

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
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

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end

  context "when we define a custom manual pause time" do
    let(:timeout) { 5000 }
    let(:max_timeout) { 5000 }
    let(:exponential_backoff) { false }

    context "when pause tracker is created" do
      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end

    context "when immediately after paused" do
      before do
        tracker.pause(1)
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused and manually expired" do
      before do
        tracker.pause(1_000)
        tracker.increment
        tracker.expire
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when not paused over timeout nor max timeout" do
      let(:times) { [0.763, 0.764] }

      before do
        tracker.pause(2)
        tracker.increment
      end

      it { assert_same false, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over max timeout" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause(1)
        tracker.increment
      end

      it { assert_same true, tracker.expired? }
      it { assert_same true, tracker.paused? }
      it { assert_equal 1, tracker.attempt }
    end

    context "when paused over timeout and resumed" do
      let(:times) { [0.763, 1.764] }

      before do
        tracker.pause(1)
        tracker.increment
        tracker.resume
      end

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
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

      it { assert_same true, tracker.expired? }
      it { assert_same false, tracker.paused? }
      it { assert_equal 0, tracker.attempt }
    end
  end
end
