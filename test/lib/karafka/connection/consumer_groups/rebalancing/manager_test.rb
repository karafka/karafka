# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new(subscription_group_id) }

  let(:partition1) { Rdkafka::Consumer::Partition.new(1, "topic_name") }
  let(:partition2) { Rdkafka::Consumer::Partition.new(4, "topic_name") }
  let(:partitions) { { "topic_name" => [partition1] } }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:event) do
    Karafka::Core::Monitoring::Event.new(
      "rebalance.partitions_revoked",
      subscription_group_id: subscription_group_id,
      tpl: partitions
    )
  end

  describe "#revoked_partitions, #on_rebalance_partitions_revoked and #changed?" do
    it { assert_same false, manager.active? }

    context "when there are no revoked partitions" do
      it { assert_equal({}, manager.revoked_partitions) }
      it { assert_same false, manager.changed? }
    end

    context "when some partitions were revoked and not assigned" do
      before { manager.on_rebalance_partitions_revoked(event) }

      it { assert_same true, manager.active? }

      it "expect to return them" do
        assert_equal({ "topic_name" => [partition1.partition] }, manager.revoked_partitions)
      end

      it { assert_same true, manager.changed? }
    end

    context "when we clear the manager" do
      before do
        manager.on_rebalance_partitions_revoked(event)
        manager.clear
      end

      it { assert_equal({}, manager.revoked_partitions) }
      it { assert_same false, manager.changed? }
    end

    context "when several revokes happen before we clear the manager" do
      before do
        [
          { "topic_name" => [partition2] },
          { "topic_name" => [partition1, partition2], "other_topic" => [partition2] }
        ].each do |tpl|
          manager.on_rebalance_partitions_revoked(
            { subscription_group_id: subscription_group_id, tpl: tpl }
          )
        end
      end

      it "expect to report the partitions of all of them, each once" do
        assert_equal(
          { "topic_name" => [4, 1], "other_topic" => [4] },
          manager.revoked_partitions
        )
      end
    end

    context "when a revoke, an assign and a revoke happen before we clear the manager" do
      before do
        manager.on_rebalance_partitions_revoked(
          { subscription_group_id: subscription_group_id, tpl: { "topic_name" => [partition2] } }
        )
        manager.on_rebalance_partitions_assigned(event)
        manager.on_rebalance_partitions_revoked(event)
      end

      it "expect to report both revocations" do
        assert_equal({ "topic_name" => [4, 1] }, manager.revoked_partitions)
      end
    end

    context "when some of the revoked partitions were assigned back" do
      before do
        manager.on_rebalance_partitions_assigned(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_assigned",
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1] }
          )
        )
        manager.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          )
        )
      end

      it { assert_same true, manager.active? }

      it "expect to include them in the revoked partitions back" do
        expected_partitions = [partition1.partition, partition2.partition]

        assert_equal({ "topic_name" => expected_partitions }, manager.revoked_partitions)
      end

      it { assert_same true, manager.changed? }
    end

    context "when rebalance is of a different subscription group" do
      before do
        manager.on_rebalance_partitions_assigned(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_assigned",
            subscription_group_id: SecureRandom.uuid,
            tpl: { "topic_name" => [partition1] }
          )
        )
        manager.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            subscription_group_id: SecureRandom.uuid,
            tpl: { "topic_name" => [partition1, partition2] }
          )
        )
      end

      it { assert_same false, manager.active? }

      it "expect to include them in the revoked partitions back" do
        assert_equal({}, manager.revoked_partitions)
      end

      it { assert_same false, manager.changed? }
    end
  end

  describe "#reassigned_partitions" do
    let(:revoke) do
      lambda do |tpl|
        manager.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            subscription_group_id: subscription_group_id,
            tpl: tpl
          )
        )
      end
    end

    let(:assign) do
      lambda do |tpl|
        manager.on_rebalance_partitions_assigned(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_assigned",
            subscription_group_id: subscription_group_id,
            tpl: tpl
          )
        )
      end
    end

    it "expect to have none without a revoke before the assign" do
      assign.call(partitions)
      revoke.call(partitions)

      assert_equal({}, manager.reassigned_partitions)
    end

    it "expect to keep those assigned back when other events follow" do
      revoke.call("topic_name" => [partition1])
      assign.call("topic_name" => [partition1, partition2])
      revoke.call("topic_name" => [partition2])
      assign.call({})

      assert_equal({ "topic_name" => [1] }, manager.reassigned_partitions)
    end

    it "expect to have those of several revokes" do
      revoke.call("topic_name" => [partition1])
      revoke.call("topic_name" => [partition2])
      assign.call("topic_name" => [partition1, partition2])

      assert_equal({ "topic_name" => [1, 4] }, manager.reassigned_partitions)
    end

    it "expect not to have those revoked again" do
      revoke.call(partitions)
      assign.call(partitions)
      revoke.call(partitions)

      assert_equal({ "topic_name" => [] }, manager.reassigned_partitions)
    end

    it "expect to forget them on clear" do
      revoke.call(partitions)
      assign.call(partitions)
      manager.clear
      assign.call(partitions)

      assert_equal({}, manager.reassigned_partitions)
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(manager) }
  end
end
