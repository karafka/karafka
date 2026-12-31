# frozen_string_literal: true

describe_current do
  let(:group) { described_class.new(0, topics) }

  let(:topic) { build(:routing_topic, kafka: { "bootstrap.servers": "kafka://kafka:9092" }) }
  let(:topics) { [topic] }

  describe "#id" do
    it do
      assert_equal(
        "#{topic.group.id}_#{topic.subscription_group_details.fetch(:name)}_0",
        group.id
      )
    end
  end

  describe "#to_s" do
    it { assert_equal group.id, group.to_s }
  end

  describe "#max_messages" do
    it { assert_equal topic.max_messages, group.max_messages }
  end

  describe "#max_wait_time" do
    it { assert_equal topic.max_wait_time, group.max_wait_time }
  end

  describe "#topics" do
    it { assert_equal [topic], group.topics }
  end

  describe "#group" do
    it { assert_equal topic.group, group.group }
  end

  describe "#consumer_group" do
    # Backwards-compatible alias of `#group`. Kept to protect the public API.
    it { assert_equal topic.group, group.consumer_group }
    it { assert_same group.group, group.consumer_group }
  end

  describe "#subscriptions" do
    it { assert_equal [topic.name], group.subscriptions }

    context "when there are inactive topics in given group" do
      let(:topic2) { build(:routing_topic).tap { |top| top.active(false) } }

      before { topics << topic2 }

      it "expect not to include inactive topics" do
        assert_equal [topic.name], group.subscriptions
      end
    end
  end

  describe "#group_id" do
    it { assert_equal topic.group.id, group.group_id }
  end

  describe "#consumer_group_id" do
    # Backwards-compatible alias of `#group_id`. Kept to protect the public API.
    it { assert_equal topic.group.id, group.consumer_group_id }
    it { assert_equal group.group_id, group.consumer_group_id }
  end

  describe "#kafka" do
    it { assert_equal Karafka::App.config.client_id, group.kafka[:"client.id"] }
    it { assert_equal "earliest", group.kafka[:"auto.offset.reset"] }
    it { assert_same false, group.kafka[:"enable.auto.offset.store"] }
    it { assert_equal topic.kafka[:"bootstrap.servers"], group.kafka[:"bootstrap.servers"] }

    context "when with group.instance.id" do
      let(:topic) do
        build(
          :routing_topic,
          kafka: {
            "bootstrap.servers": "kafka://kafka:9092",
            "group.instance.id": "test"
          }
        )
      end

      context "when not operating in a swarm node" do
        it "expect group.instance.id not to use node.id" do
          assert_equal "test_0", group.kafka[:"group.instance.id"]
        end
      end

      context "when operating in a swarm node" do
        before { Karafka::App.config.swarm.node = build(:swarm_node, id: 3) }

        after { Karafka::App.config.swarm.node = false }

        it "expect group.instance.id to use node.id" do
          assert_equal "test_3_0", group.kafka[:"group.instance.id"]
        end
      end
    end

    context "when cooperative-sticky mode when client.id was configured directly" do
      let(:client_id) { group.kafka[:"client.id"] }

      let(:topic) do
        build(
          :routing_topic,
          kafka: {
            "bootstrap.servers": "kafka://kafka:9092",
            "partition.assignment.strategy": "cooperative-sticky",
            "client.id": "test"
          }
        )
      end

      it "expect to use the directly configured client.id" do
        assert_equal "test", client_id
      end
    end

    context "when cooperative-sticky mode when client.id is not set" do
      let(:client_id) { group.kafka[:"client.id"] }

      let(:topic) do
        build(
          :routing_topic,
          kafka: {
            "bootstrap.servers": "kafka://kafka:9092",
            "partition.assignment.strategy": "cooperative-sticky"
          }
        )
      end

      it "expect to use the config client.id" do
        assert_equal Karafka::App.config.client_id, client_id
      end
    end

    context "when client.id is not set but rebalance is not cooperative-sticky" do
      let(:client_id) { group.kafka[:"client.id"] }

      let(:topic) do
        build(
          :routing_topic,
          kafka: {
            "bootstrap.servers": "kafka://kafka:9092",
            "partition.assignment.strategy": "anything-else"
          }
        )
      end

      it "expect to use the config client.id" do
        assert_equal Karafka::App.config.client_id, client_id
      end
    end
  end

  describe "#active?" do
    context "when there are no topics in the subscription group" do
      it { assert_same true, group.active? }
    end

    context "when our subscription group name is in server subscription groups" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:subscription_groups, topic.subscription_group_details.fetch(:name))
      end

      it { assert_same true, group.active? }
    end

    context "when our subscription group name is not in server subscription groups" do
      before do
        Karafka::App
          .config
          .internal
          .routing
          .activity_manager
          .include(:subscription_groups, "na")
      end

      it { assert_same false, group.active? }
    end
  end

  describe "#eager_rebalance?" do
    let(:topic) { build(:routing_topic, kafka: kafka) }
    let(:kafka) { { "bootstrap.servers": "kafka://kafka:9092" } }

    context "when no assignment strategy is configured" do
      it { assert_same true, group.eager_rebalance? }
    end

    context "when eager strategies are configured" do
      let(:kafka) do
        {
          "bootstrap.servers": "kafka://kafka:9092",
          "partition.assignment.strategy": "range,roundrobin"
        }
      end

      it { assert_same true, group.eager_rebalance? }
    end

    context "when cooperative-sticky is configured" do
      let(:kafka) do
        {
          "bootstrap.servers": "kafka://kafka:9092",
          "partition.assignment.strategy": "cooperative-sticky"
        }
      end

      it { assert_same false, group.eager_rebalance? }
    end

    context "when the KIP-848 consumer protocol is configured" do
      let(:kafka) do
        {
          "bootstrap.servers": "kafka://kafka:9092",
          "group.protocol": "consumer"
        }
      end

      it { assert_same false, group.eager_rebalance? }
    end

    context "when the KIP-848 consumer protocol is configured with uppercase letters" do
      let(:kafka) do
        {
          "bootstrap.servers": "kafka://kafka:9092",
          "group.protocol": "CONSUMER"
        }
      end

      it { assert_same false, group.eager_rebalance? }
    end
  end

  describe "#refresh" do
    context "when node reference is changed" do
      let(:node) { build(:swarm_node, id: 2) }
      let(:pre_id) { group.kafka[:"group.instance.id"] }
      let(:post_id) { group.kafka[:"group.instance.id"] }

      let(:topic) do
        build(
          :routing_topic,
          kafka: {
            "bootstrap.servers": "kafka://kafka:9092",
            "group.instance.id": "test"
          }
        )
      end

      before do
        pre_id
        Karafka::App.config.swarm.node = node
        group.refresh
        post_id
      end

      after { Karafka::App.config.swarm.node = false }

      it "expect to refresh the group.instance.id" do
        assert_equal "test_0", pre_id
        assert_equal "test_2_0", post_id
      end
    end
  end
end
