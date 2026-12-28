# frozen_string_literal: true

describe_current do
  let(:cleaner) { described_class.new(subscription_group, buffer, manager) }
  let(:manager) { Karafka::Connection::ConsumerGroups::Rebalancing::Manager.new(subscription_group) }

  let(:partition1) { Rdkafka::Consumer::Partition.new(1, "topic_name") }
  let(:partition2) { Rdkafka::Consumer::Partition.new(4, "topic_name") }
  let(:partition3) { Rdkafka::Consumer::Partition.new(2, "topic_name") }
  let(:partition4) { Rdkafka::Consumer::Partition.new(1, "other_topic_name") }
  let(:partition5) { Rdkafka::Consumer::Partition.new(4, "other_topic_name") }
  let(:partitions) { { "topic_name" => [partition1] } }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:buffer) { Karafka::Connection::RawMessagesBuffer.new }
  let(:assign_event) { { subscription_group_id: subscription_group_id, tpl: partitions } }
  let(:revoke_event) { { subscription_group_id: subscription_group_id, tpl: partitions } }
  let(:offsets) do
    result = []
    buffer.each { |_topic, _partition, messages| result.concat(messages.map(&:offset)) }
    result
  end

  def fetched(offset, topic: "topic_name", partition: partition1.partition)
    build(:kafka_fetched_message, topic: topic, partition: partition, offset: offset)
  end

  describe "#on_rebalance_partitions_assigned" do
    context "when an assigned partition is assigned again without a revoke" do
      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
        buffer << fetched(18_009)
      end

      it "expect the batch not to go back in offsets" do
        assert_equal([18_009], offsets)
      end

      it { assert_equal 1, buffer.size }
    end

    context "when the buffer holds messages of partitions that were not assigned" do
      before do
        buffer << fetched(7, partition: partition2.partition)
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep them" do
        assert_equal([7], offsets)
      end
    end

    context "when an assign without a revoke takes an owned partition away" do
      before do
        owned = { "topic_name" => [partition1, partition2] }
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: subscription_group_id, tpl: owned }
        )
        cleaner.on_rebalance_partitions_assigned(
          { subscription_group_id: subscription_group_id, tpl: owned }
        )
        manager.clear
        buffer << fetched(7)
        buffer << fetched(17, partition: partition2.partition)
        buffer << fetched(27, partition: partition3.partition)
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to drop the messages of the assigned and of the taken away partitions" do
        assert_equal([27], offsets)
      end
    end

    context "when an assign of fewer partitions happens on cooperative-sticky" do
      let(:subscription_group) do
        build(:routing_subscription_group).tap do |sub_group|
          config = sub_group.kafka.merge("partition.assignment.strategy": "cooperative-sticky")
          sub_group.stubs(:kafka).returns(config)
        end
      end

      before do
        owned = { "topic_name" => [partition1, partition2] }
        manager.on_rebalance_partitions_assigned(
          { subscription_group_id: subscription_group_id, tpl: owned }
        )
        manager.clear
        buffer << fetched(7)
        buffer << fetched(17, partition: partition2.partition)
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep the messages, because incremental assigns take nothing away" do
        assert_equal([7, 17], offsets)
      end
    end

    context "when the assign lists two topics with two partitions each" do
      let(:assign_event) do
        {
          subscription_group_id: subscription_group_id,
          tpl: {
            "topic_name" => [partition1, partition2],
            "other_topic_name" => [partition4, partition5]
          }
        }
      end

      before do
        buffer << fetched(1)
        buffer << fetched(2, partition: partition2.partition)
        buffer << fetched(3, topic: "other_topic_name")
        buffer << fetched(4, topic: "other_topic_name", partition: partition5.partition)
        buffer << fetched(5, partition: partition3.partition)
        buffer << fetched(6, topic: "other_topic_name", partition: 9)
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to remove only the messages of the assigned partitions" do
        assert_equal([5, 6], offsets)
      end
    end

    context "when the partition was revoked and assigned back" do
      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        manager.on_rebalance_partitions_revoked(revoke_event)
        cleaner.on_rebalance_partitions_revoked(revoke_event)
        manager.on_rebalance_partitions_assigned(assign_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
        buffer << fetched(18_009)
      end

      it { assert_equal([18_009], offsets) }
    end

    context "when the assign is of a different subscription group" do
      before do
        buffer << fetched(18_009)
        cleaner.on_rebalance_partitions_assigned(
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
        cleaner.on_rebalance_partitions_assigned(assign_event)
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
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep the buffered messages, because the assign cannot re-list owned ones" do
        assert_equal((18_009..18_025).to_a, offsets)
      end
    end
  end

  describe "#on_rebalance_partitions_revoked" do
    before do
      buffer << fetched(1)
      buffer << fetched(7, partition: partition2.partition)
      buffer << fetched(7, partition: partition2.partition)
    end

    context "when the revoke is of our subscription group" do
      before do
        manager.on_rebalance_partitions_revoked(revoke_event)
        cleaner.on_rebalance_partitions_revoked(revoke_event)
      end

      it "expect to remove revoked partitions messages and duplicates of the remaining ones" do
        assert_equal([7], offsets)
      end
    end

    context "when the revoke is of a different subscription group" do
      before do
        cleaner.on_rebalance_partitions_revoked(
          { subscription_group_id: SecureRandom.uuid, tpl: partitions }
        )
      end

      it { assert_equal([1, 7, 7], offsets) }
    end
  end

  describe "#on_rebalance_partitions_revoked with two topics and two partitions each" do
    let(:revoke_event) do
      {
        subscription_group_id: subscription_group_id,
        tpl: {
          "topic_name" => [partition1, partition2],
          "other_topic_name" => [partition4, partition5]
        }
      }
    end

    before do
      buffer << fetched(1)
      buffer << fetched(2, partition: partition2.partition)
      buffer << fetched(3, topic: "other_topic_name")
      buffer << fetched(4, topic: "other_topic_name", partition: partition5.partition)
      buffer << fetched(5, partition: partition3.partition)
      buffer << fetched(6, topic: "other_topic_name", partition: 9)
      manager.on_rebalance_partitions_revoked(revoke_event)
      cleaner.on_rebalance_partitions_revoked(revoke_event)
    end

    it "expect to remove only the messages of the revoked partitions" do
      assert_equal([5, 6], offsets)
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(cleaner) }
  end
end
