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
