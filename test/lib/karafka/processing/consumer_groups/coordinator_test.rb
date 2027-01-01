# frozen_string_literal: true

describe_current do
  let(:coordinator) { described_class.new(topic, partition, pause_tracker) }
  let(:topic) { build(:routing_topic) }
  let(:partition) { 0 }
  let(:pause_tracker) { build(:time_trackers_pause) }
  # Minitest reserves `message`
  let(:consumed_message) { build(:messages_message) }

  describe "#last_polled_at" do
    it { assert_operator coordinator.last_polled_at, :>, 0 }
  end

  describe "#pause_tracker" do
    it { assert_equal pause_tracker, coordinator.pause_tracker }
  end

  describe "#start" do
    before { coordinator.start([consumed_message]) }

    it { assert_same true, coordinator.success? }
    it { assert_same false, coordinator.revoked? }
    it { assert_same false, coordinator.manual_pause? }
    it { assert_same false, coordinator.manual_seek? }

    context "when previous coordinator usage had a manual pause" do
      before do
        pause_tracker.pause
        coordinator.manual_pause
        coordinator.start([consumed_message])
      end

      it { assert_same true, coordinator.success? }
      it { assert_same false, coordinator.revoked? }
      it { assert_same false, coordinator.manual_pause? }
    end

    context "when previous coordinator usage had a manual seek" do
      before do
        coordinator.manual_seek
        coordinator.start([consumed_message])
      end

      it { assert_same true, coordinator.success? }
      it { assert_same false, coordinator.revoked? }
      it { assert_same false, coordinator.manual_seek? }
    end
  end

  describe "#increment" do
    before { coordinator.increment(:consume) }

    it { assert_same false, coordinator.success? }
    it { assert_same false, coordinator.revoked? }
  end

  describe "#decrement" do
    context "when we would go below zero jobs" do
      it "expect to raise error" do
        expected_error = Karafka::Errors::InvalidCoordinatorStateError

        assert_raises(expected_error) { coordinator.decrement(:consume) }
      end
    end

    context "when decrementing from regular jobs count to zero" do
      before do
        coordinator.increment(:consume)
        coordinator.decrement(:consume)
      end

      it { assert_same true, coordinator.success? }
      it { assert_same false, coordinator.revoked? }
    end

    context "when decrementing from regular jobs count not to zero" do
      before do
        coordinator.increment(:consume)
        coordinator.increment(:consume)
        coordinator.decrement(:consume)
      end

      it { assert_same false, coordinator.success? }
      it { assert_same false, coordinator.revoked? }
    end

    context "when returning the number of jobs left" do
      before do
        coordinator.increment(:consume)
        coordinator.increment(:consume)
      end

      it "expect to return the number of jobs left after each decrementation" do
        assert_equal 1, coordinator.decrement(:consume)
        assert_equal 0, coordinator.decrement(:consume)
      end
    end
  end

  describe "#synchronize" do
    it "expect to run provided code" do
      value = 0
      coordinator.synchronize { value += 1 }

      assert_equal 1, value
    end

    context "when already in synchronize" do
      it "expect to run provided code" do
        value = 0
        coordinator.synchronize { coordinator.synchronize { value += 1 } }

        assert_equal 1, value
      end
    end
  end

  describe "#success?" do
    context "when there were no jobs" do
      it { assert_same true, coordinator.success? }
    end

    context "when there is a job running" do
      before { coordinator.increment(:consume) }

      it { assert_same false, coordinator.success? }
    end

    context "when there are no jobs running and all the finished are success" do
      before { coordinator.success!(0) }

      it { assert_same true, coordinator.success? }
    end

    context "when there are jobs running and all the finished are success" do
      before do
        coordinator.success!(0)
        coordinator.increment(:consume)
      end

      it { assert_same false, coordinator.success? }
    end

    context "when there are no jobs running and not all the jobs finished with success" do
      before do
        coordinator.success!(0)
        coordinator.failure!(1, StandardError.new)
      end

      it { assert_same false, coordinator.success? }
      it { assert_same true, coordinator.failure? }
    end
  end

  describe "#revoke and #revoked?" do
    before { coordinator.revoke }

    it { assert_same true, coordinator.revoked? }
  end

  describe "#marked?" do
    context "when having newly created coordinator" do
      it { assert_same false, coordinator.marked? }
    end

    context "when any new seek offset was assigned" do
      before { coordinator.seek_offset = 0 }

      it { assert_same true, coordinator.marked? }
    end
  end

  describe "#eofed?" do
    context "when having newly created coordinator" do
      it { assert_same false, coordinator.eofed? }
    end

    context "when was eofed" do
      before { coordinator.eofed = true }

      it { assert_same true, coordinator.eofed? }
    end
  end

  describe "#seek_applied" do
    it { assert_nil coordinator.seek_applied }
  end

  describe "#skip_eof!" do
    it { assert_same false, coordinator.skip_eof! }
  end

  describe "#manual_pause and manual_pause?" do
    context "when there is no pause" do
      it { assert_same false, coordinator.manual_pause? }
    end

    context "when there is a system pause" do
      before { pause_tracker.pause }

      it { assert_same false, coordinator.manual_pause? }
    end

    context "when there is a manual pause" do
      before do
        pause_tracker.pause
        coordinator.manual_pause
      end

      it { assert_same true, coordinator.manual_pause? }
    end
  end

  describe "#manual_seek and manual_seek?" do
    context "when there is no seek" do
      it { assert_same false, coordinator.manual_seek? }
    end

    context "when there is a manual seek" do
      before { coordinator.manual_seek }

      it { assert_same true, coordinator.manual_seek? }
    end
  end
end
