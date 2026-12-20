# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new(subscription_group, buffer) }

  let(:partition1) { Rdkafka::Consumer::Partition.new(1, "topic_name") }
  let(:partition2) { Rdkafka::Consumer::Partition.new(4, "topic_name") }
  let(:partitions) { { "topic_name" => [partition1] } }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:event) { { subscription_group_id: subscription_group_id, tpl: partitions } }
  let(:buffer) { Karafka::Connection::RawMessagesBuffer.new }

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
  end

  describe "#on_rebalance_partitions_assigned and the buffer" do
    let(:assign_event) { { subscription_group_id: subscription_group_id, tpl: partitions } }
    let(:revoke_event) { { subscription_group_id: subscription_group_id, tpl: partitions } }
    let(:offsets) do
      result = []
      buffer.each { |_topic, _partition, messages| result.concat(messages.map(&:offset)) }
      result
    end

    def fetched(offset, partition: partition1.partition)
      build(:kafka_fetched_message, topic: "topic_name", partition: partition, offset: offset)
    end

    # librdkafka can assign an assigned partition again without a revoke (an eager rejoin while
    # its assign call is pending). The assign restarts the fetch from the committed offset, so
    # what was fetched under the previous assignment comes again
    context "when an assigned partition is assigned again without a revoke" do
      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_assigned(assign_event)
        buffer << fetched(18_009)
      end

      it "expect the batch not to go back in offsets" do
        assert_equal([18_009], offsets)
      end

      it { assert_equal 1, buffer.size }

      it { assert_same true, manager.changed? }
    end

    context "when the buffer holds messages of partitions that were not assigned" do
      before do
        buffer << fetched(7, partition: partition2.partition)
        manager.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep them" do
        assert_equal([7], offsets)
      end
    end

    context "when the partition was revoked and assigned back" do
      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_revoked(revoke_event)
        manager.on_rebalance_partitions_assigned(assign_event)
        buffer << fetched(18_009)
      end

      it { assert_equal([18_009], offsets) }
    end

    context "when the assign is of a different subscription group" do
      before do
        buffer << fetched(18_009)
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: SecureRandom.uuid, tpl: partitions }
        )
      end

      it { assert_equal([18_009], offsets) }
    end

    context "when the subscription group uses cooperative-sticky" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          config = sub_group.kafka.merge("partition.assignment.strategy": "cooperative-sticky")
          sub_group.stubs(:kafka).returns(config)
        end
      end

      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep the buffered messages, because the assign cannot re-list owned ones" do
        assert_equal((18_009..18_025).to_a, offsets)
      end
    end

    context "when the subscription group uses the KIP-848 consumer protocol" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          config = sub_group.kafka.merge("group.protocol": "consumer")
          sub_group.stubs(:kafka).returns(config)
        end
      end

      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep the buffered messages, because the assign cannot re-list owned ones" do
        assert_equal((18_009..18_025).to_a, offsets)
      end
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(manager) }
  end
end
