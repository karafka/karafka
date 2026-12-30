# frozen_string_literal: true

describe_current do
  let(:cleaner) { described_class.new(subscription_group, buffer) }

  let(:partition1) { Rdkafka::Consumer::Partition.new(1, "topic_name") }
  let(:partition2) { Rdkafka::Consumer::Partition.new(4, "topic_name") }
  let(:partition3) { Rdkafka::Consumer::Partition.new(2, "topic_name") }
  let(:partitions) { { "topic_name" => [partition1] } }
  let(:subscription_group) { build(:routing_subscription_group) }
  let(:subscription_group_id) { subscription_group.id }
  let(:buffer) { Karafka::Connection::RawMessagesBuffer.new }
  let(:assign_event) do
    Karafka::Core::Monitoring::Event.new(
      "rebalance.partitions_assigned",
      subscription_group_id: subscription_group_id,
      tpl: partitions
    )
  end
  let(:revoke_event) do
    Karafka::Core::Monitoring::Event.new(
      "rebalance.partitions_revoked",
      subscription_group_id: subscription_group_id,
      tpl: partitions
    )
  end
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
        cleaner.on_rebalance_partitions_assigned(assign_event)
      end

      it "expect to keep them" do
        assert_equal([7], offsets)
      end
    end

    context "when the partition was revoked and assigned back" do
      before do
        (18_009..18_025).each { |offset| buffer << fetched(offset) }
        cleaner.on_rebalance_partitions_revoked(revoke_event)
        cleaner.on_rebalance_partitions_assigned(assign_event)
        buffer << fetched(18_009)
      end

      it { assert_equal([18_009], offsets) }
    end

    context "when the assign is of a different subscription group" do
      before do
        buffer << fetched(18_009)
        cleaner.on_rebalance_partitions_assigned(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_assigned",
            subscription_group_id: SecureRandom.uuid,
            tpl: partitions
          )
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
      before { cleaner.on_rebalance_partitions_revoked(revoke_event) }

      it "expect to remove revoked partitions messages and duplicates of the remaining ones" do
        assert_equal([7], offsets)
      end
    end

    context "when the revoke is of a different subscription group" do
      before do
        cleaner.on_rebalance_partitions_revoked(
          Karafka::Core::Monitoring::Event.new(
            "rebalance.partitions_revoked",
            subscription_group_id: SecureRandom.uuid,
            tpl: partitions
          )
        )
      end

      it { assert_equal([1, 7, 7], offsets) }
    end
  end

  describe "#remove_revoked_and_duplicated_messages" do
    before do
      buffer << fetched(1)
      buffer << fetched(7, partition: partition2.partition)
      buffer << fetched(7, partition: partition2.partition)
    end

    it "expect to remove revoked partitions messages and duplicates of the remaining ones" do
      cleaner.remove_revoked_and_duplicated_messages("topic_name" => [partition1.partition])

      assert_equal([7], offsets)
    end

    it "expect to remove only duplicates when nothing was revoked" do
      cleaner.remove_revoked_and_duplicated_messages({})

      assert_equal([1, 7], offsets)
    end
  end

  %w[assigned revoked].each do |type|
    describe "#on_rebalance_partitions_#{type} with many topics and partitions" do
      let(:partitions) do
        {
          "topic_name" => [partition1, partition2],
          "other_topic_name" => [partition1, partition3]
        }
      end

      before do
        buffer << fetched(1)
        buffer << fetched(2, partition: 4)
        buffer << fetched(3, partition: 2)
        buffer << fetched(4, topic: "other_topic_name")
        buffer << fetched(5, topic: "other_topic_name", partition: 2)
        buffer << fetched(6, topic: "other_topic_name", partition: 4)

        cleaner.public_send(
          :"on_rebalance_partitions_#{type}",
          { subscription_group_id: subscription_group_id, tpl: partitions }
        )
      end

      it "expect to remove only the messages of the listed partitions" do
        assert_equal([3, 6], offsets)
      end
    end
  end

  describe "events mapping" do
    it { assert_same true, NotificationsChecker.valid?(cleaner) }
  end
end
