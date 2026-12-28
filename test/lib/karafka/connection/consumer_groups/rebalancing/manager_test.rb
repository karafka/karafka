# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new(subscription_group) }

  let(:partition1) { Rdkafka::Consumer::Partition.new(1, "topic_name") }
  let(:partition2) { Rdkafka::Consumer::Partition.new(4, "topic_name") }
  let(:partition3) { Rdkafka::Consumer::Partition.new(2, "other_topic_name") }
  let(:partitions) { { "topic_name" => [partition1] } }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:event) { { subscription_group_id: subscription_group_id, tpl: partitions } }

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

    context "when some of the revoked partitions were assigned back" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1] }
          }
        )
        manager.on_rebalance_partitions_revoked(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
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
          {
            subscription_group_id: SecureRandom.uuid,
            tpl: { "topic_name" => [partition1] }
          }
        )
        manager.on_rebalance_partitions_revoked(
          {
            subscription_group_id: SecureRandom.uuid,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
      end

      it { assert_same false, manager.active? }

      it "expect to include them in the revoked partitions back" do
        assert_equal({}, manager.revoked_partitions)
      end

      it { assert_same false, manager.changed? }
    end

    context "when partitions are assigned for the first time" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
      end

      it "expect not to report any revocation" do
        assert_equal({}, manager.revoked_partitions)
      end
    end

    context "when an assign without a revoke takes an owned partition away" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
      end

      it "expect to report the taken away partition as revoked" do
        assert_equal({ "topic_name" => [partition2.partition] }, manager.revoked_partitions)
      end

      it { assert_same true, manager.changed? }
    end

    context "when an assign without a revoke takes all the owned partitions away" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: subscription_group_id, tpl: {} }
        )
      end

      it "expect to report all of them as revoked" do
        expected_partitions = [partition1.partition, partition2.partition]

        assert_equal({ "topic_name" => expected_partitions }, manager.revoked_partitions)
      end
    end

    context "when an assign without a revoke drops a whole owned topic" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1], "other_topic_name" => [partition3] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
      end

      it "expect to report the partitions of the dropped topic as revoked" do
        assert_equal(
          { "other_topic_name" => [partition3.partition] },
          manager.revoked_partitions
        )
      end
    end

    context "when assigns without a revoke take partitions of one topic away one after another" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: subscription_group_id, tpl: {} }
        )
      end

      it "expect to report both taken away partitions as revoked" do
        expected_partitions = [partition2.partition, partition1.partition]

        assert_equal({ "topic_name" => expected_partitions }, manager.revoked_partitions)
      end
    end

    context "when an assign without a revoke repeats the assignment that took partitions away" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1], "other_topic_name" => [partition3] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
      end

      it "expect to report no revocations, because the taken away ones were already reported" do
        assert_empty manager.revoked_partitions
      end
    end

    context "when a regular revoke precedes the assign" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.on_rebalance_partitions_revoked(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
      end

      it "expect not to report a revocation again" do
        assert_equal({}, manager.revoked_partitions)
      end
    end

    context "when an assign follows a revoke before the manager was cleared" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.on_rebalance_partitions_revoked(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.on_rebalance_partitions_assigned(event)
      end

      it "expect to keep reporting the partitions revoked before the assign" do
        expected_partitions = [partition1.partition, partition2.partition]

        assert_equal({ "topic_name" => expected_partitions }, manager.revoked_partitions)
      end
    end

    context "when a later assign gives back a partition an earlier assign took away" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
      end

      it "expect to keep reporting the taken away partition as revoked" do
        assert_equal({ "topic_name" => [partition2.partition] }, manager.revoked_partitions)
      end
    end

    context "when a revoke follows an assign that took a partition away" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(event)
        manager.on_rebalance_partitions_revoked(event)
      end

      it "expect to report both the taken away and the revoked partitions" do
        expected_partitions = [partition2.partition, partition1.partition]

        assert_equal({ "topic_name" => expected_partitions }, manager.revoked_partitions)
      end
    end

    context "when we clear the manager after owning partitions" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
      end

      it "expect a later assign to still report the partitions it takes away" do
        manager.on_rebalance_partitions_assigned(event)

        assert_equal({ "topic_name" => [partition2.partition] }, manager.revoked_partitions)
      end
    end

    context "when the assign is of a different subscription group" do
      before do
        manager.on_rebalance_partitions_assigned(
          {
            subscription_group_id: subscription_group_id,
            tpl: { "topic_name" => [partition1, partition2] }
          }
        )
        manager.clear
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: SecureRandom.uuid, tpl: partitions }
        )
      end

      it "expect not to report any revocation" do
        assert_equal({}, manager.revoked_partitions)
      end
    end
  end

  describe "#clear_owned_partitions" do
    before do
      manager.on_rebalance_partitions_assigned(
        {
          subscription_group_id: subscription_group_id,
          tpl: { "topic_name" => [partition1, partition2] }
        }
      )
      manager.clear_owned_partitions
      manager.clear
      manager.on_rebalance_partitions_assigned(event)
    end

    it "expect the next assign to report no revocations" do
      assert_equal({}, manager.revoked_partitions)
    end
  end

  describe "incremental assignment protocols" do
    {
      "cooperative-sticky" => { "partition.assignment.strategy": "cooperative-sticky" },
      "the KIP-848 consumer protocol" => { "group.protocol": "consumer" }
    }.each do |name, kafka_overrides|
      context "when the subscription group uses #{name}" do
        let(:subscription_group) do
          build(:routing_subscription_group).tap do |sub_group|
            config = sub_group.kafka.merge(kafka_overrides)
            sub_group.stubs(:kafka).returns(config)
          end
        end

        before do
          manager.on_rebalance_partitions_assigned(
            {
              subscription_group_id: subscription_group_id,
              tpl: { "topic_name" => [partition1, partition2] }
            }
          )
          manager.clear
          manager.on_rebalance_partitions_assigned(event)
        end

        it "expect an assign of fewer partitions to report no revocations" do
          assert_equal({}, manager.revoked_partitions)
        end

        it "expect a second revoke to replace the first one" do
          manager.on_rebalance_partitions_revoked(event)
          manager.on_rebalance_partitions_revoked(
            {
              subscription_group_id: subscription_group_id,
              tpl: { "topic_name" => [partition2] }
            }
          )

          assert_equal({ "topic_name" => [partition2.partition] }, manager.revoked_partitions)
        end
      end
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(manager) }
  end
end
