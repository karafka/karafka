# frozen_string_literal: true

describe_current do
  let(:consumer_group) { described_class.new(group_name) }

  let(:group_name) { rand.to_s }

  describe "after initialize" do
    it "expect not to have any topics yet" do
      assert_empty consumer_group.topics
    end
  end

  describe "#id" do
    it "expect not to namespace id with application client_id" do
      old_client_id = Karafka::App.config.client_id
      Karafka::App.config.client_id = "example_client"

      consumer_group = described_class.new("consumers")
      assert_equal "consumers", consumer_group.id

      Karafka::App.config.client_id = old_client_id
    end
  end

  describe "#topic=" do
    let(:built_topic) do
      # assigning block to a "=" method does not work normally
      consumer_group.public_send(:topic=, :topic_name) do
        consumer Class.new(Karafka::BaseConsumer)
      end
    end

    before { built_topic }

    it { assert_equal 1, consumer_group.topics.size }
    it { assert_equal :topic_name.to_s, built_topic.name }
  end

  describe "#subscription_groups" do
    context "when there are not topics defined" do
      it { assert_equal [], consumer_group.subscription_groups }
    end

    context "when there are some topics defined" do
      let(:subscription_group) { consumer_group.subscription_groups.first }
      let(:built_topic) do
        consumer_group.public_send(:topic=, :topic_name) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      before { built_topic }

      it { assert_kind_of Karafka::Routing::SubscriptionGroup, subscription_group }
    end
  end

  describe "#active?" do
    context "when there are no topics in the consumer group" do
      it { assert_same true, consumer_group.active? }
    end

    context "when our consumer group name is in server consumer groups" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:consumer_groups, group_name)
      end

      it { assert_same true, consumer_group.active? }
    end

    context "when our consumer group name is not in server consumer groups" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:consumer_groups, "na")
      end

      it { assert_same false, consumer_group.active? }
    end
  end

  describe "#group_config" do
    it "has no group configs by default" do
      assert_empty consumer_group.group_configs
    end

    it "keeps each call entries" do
      consumer_group.group_config("consumer.session.timeout.ms" => 60_000)
      consumer_group.group_config("consumer.heartbeat.interval.ms" => 6_000)

      assert_equal(
        [
          { "consumer.session.timeout.ms" => 60_000 },
          { "consumer.heartbeat.interval.ms" => 6_000 }
        ],
        consumer_group.group_configs
      )
    end
  end

  describe "#to_h" do
    let(:casted_consumer_group) { consumer_group.to_h }

    it { assert_includes casted_consumer_group.keys, :topics }
    it { assert_includes casted_consumer_group.keys, :id }

    context "when there are topics inside" do
      let(:built_topic) do
        consumer_group.public_send(:topic=, :topic_name) do
          consumer Class.new(Karafka::BaseConsumer)
        end
      end

      before { built_topic }

      it "expect to have them casted to hash as well" do
        assert_equal built_topic.to_h, casted_consumer_group[:topics].first
      end
    end
  end
end
