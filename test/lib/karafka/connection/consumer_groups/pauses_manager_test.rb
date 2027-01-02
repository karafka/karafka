# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new }

  let(:topic) { build(:routing_topic) }
  let(:partition) { rand(0..100) }
  let(:fetched_pause) { manager.fetch(topic, partition) }

  describe "#fetch" do
    context "when a pause is already present" do
      let(:prefetch_pause) { manager.fetch(topic, partition) }

      before { prefetch_pause }

      it { assert_equal prefetch_pause, fetched_pause }
    end

    context "when pause for given topic partition was not present" do
      it { assert_kind_of Karafka::TimeTrackers::Pause, fetched_pause }
    end
  end

  describe "#hold" do
    let(:paused) { manager.fetch(topic, 1) }
    let(:not_paused) { manager.fetch(topic, 2) }

    before do
      not_paused
      paused.pause(1_000)
    end

    it "expect to replace only the active pauses" do
      started_at = paused.started_at
      manager.hold

      refute_equal started_at, paused.started_at
      assert_same true, paused.paused?
      assert_same false, not_paused.paused?
    end
  end

  describe "#resume" do
    let(:yielded) { [] }

    context "when there is no pause that is expired" do
      before { fetched_pause }

      it "expect not to yield" do
        manager.resume { |*args| yielded << args }

        assert_empty yielded
      end
    end

    context "when there is a paused and expired pause" do
      before do
        fetched_pause.pause
        sleep 0.001
      end

      it "expect to resume it" do
        manager.resume { nil }

        assert_same false, fetched_pause.paused?
        assert_same true, fetched_pause.expired?
      end

      it "expect to yield upon it with pause ownership details" do
        manager.resume { |*args| yielded << args }

        assert_equal [[topic, partition]], yielded
      end
    end

    context "when only some of the paused partitions are expired" do
      let(:other_topic) { build(:routing_topic) }

      before do
        manager.fetch(topic, 1).pause(100_000)
        manager.fetch(topic, 2).pause(100_000)
        manager.fetch(topic, 2).expire
        manager.fetch(other_topic, 3).pause(100_000)
        manager.fetch(other_topic, 3).expire
      end

      it "expect to resume and yield only the expired ones" do
        manager.resume { |*args| yielded << args }

        assert_equal [[topic, 2], [other_topic, 3]], yielded
        assert_same true, manager.fetch(topic, 1).paused?
        assert_same false, manager.fetch(topic, 2).paused?
        assert_same false, manager.fetch(other_topic, 3).paused?
      end
    end

    context "when there are many partitions and none has an expired pause" do
      let(:pauses) { Array.new(100) { |i| manager.fetch(topic, i) } }

      let(:allocated) do
        # Warm up, so one-time allocations are not counted
        manager.resume { nil }

        before = GC.stat(:total_allocated_objects)
        manager.resume { nil }
        GC.stat(:total_allocated_objects) - before
      end

      before do
        skip("GC allocation stats are not available") unless GC.stat.key?(:total_allocated_objects)

        pauses
      end

      it "expect not to allocate per partition that is not paused" do
        assert_operator allocated, :<, 10
      end

      it "expect not to allocate per paused partition" do
        pauses.each { |pause| pause.pause(100_000) }

        assert_operator allocated, :<, 10
      end
    end

    context "when a new pause starts right after the expiry check" do
      before do
        fetched_pause.pause(100_000)
        fetched_pause.expire

        fetched_pause.stubs(:expired?).with do
          fetched_pause.hold

          true
        end.returns(true)
      end

      it "expect not to resume it nor to yield" do
        manager.resume { |*args| yielded << args }

        assert_empty yielded
        assert_same true, fetched_pause.paused?
      end
    end

    context "when a pause starts from another thread while we yield" do
      let(:pausing) { [] }

      before do
        fetched_pause.pause(100_000)
        fetched_pause.expire
      end

      it "expect it to wait until the yield ends and to stay paused" do
        manager.resume do
          pausing << Thread.new { fetched_pause.pause(100_000) }

          assert_nil pausing.first.join(0.2)
        end

        pausing.each(&:join)

        assert_same true, fetched_pause.paused?
        assert_same false, fetched_pause.expired?
      end
    end
  end

  describe "#revoke" do
    context "when a pause is present and currently paused" do
      before do
        fetched_pause.increment
        fetched_pause.increment
        fetched_pause.pause
      end

      it "expect to reset its attempt count" do
        manager.revoke(topic, partition)

        assert_equal 0, fetched_pause.attempt
      end

      it "expect to keep the same tracker instance (not remove it)" do
        manager.revoke(topic, partition)

        assert_equal fetched_pause, manager.fetch(topic, partition)
      end

      it "expect to leave it paused" do
        manager.revoke(topic, partition)

        assert_same true, fetched_pause.paused?
      end
    end

    context "when a pause is present but not currently paused" do
      before do
        fetched_pause.increment
        fetched_pause.increment
      end

      it "expect to remove its tracker entirely" do
        manager.revoke(topic, partition)

        refute_equal fetched_pause, manager.fetch(topic, partition)
      end

      it "expect a freshly fetched tracker afterwards to have a reset attempt count" do
        manager.revoke(topic, partition)

        assert_equal 0, manager.fetch(topic, partition).attempt
      end
    end
  end

  describe "#delete" do
    context "when the topic partition pause is the only one for that topic" do
      before { fetched_pause }

      it "expect to remove it and drop the topic entry" do
        manager.delete(topic, partition)
        pauses = manager.instance_variable_get(:@pauses)

        refute pauses.key?(topic)
      end
    end

    context "when the topic has other paused partitions left" do
      let(:other_partition) { partition + 1 }
      let(:other_pause) { manager.fetch(topic, other_partition) }

      before do
        fetched_pause
        other_pause
      end

      it "expect to remove only the given partition" do
        manager.delete(topic, partition)
        pauses = manager.instance_variable_get(:@pauses)

        assert_equal({ other_partition => other_pause }, pauses[topic])
      end
    end
  end
end
