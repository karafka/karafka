# frozen_string_literal: true

describe Karafka::Declaratives::Builder do
  let(:builder) { described_class.new }

  describe "#draw" do
    it "evaluates the block in the builder context" do
      builder.draw do
        topic :orders do
          partitions 10
          replication_factor 3
        end
      end

      topics = builder.topics
      assert_equal 1, topics.size
      assert_equal "orders", topics.first.name
      assert_equal 10, topics.first.partitions
      assert_equal 3, topics.first.replication_factor
    end

    it "supports multiple draw calls (additive)" do
      builder.draw do
        topic :orders do
          partitions 10
        end
      end

      builder.draw do
        topic :events do
          partitions 50
        end
      end

      assert_equal 2, builder.topics.size
    end

    it "supports config entries inside topic blocks" do
      builder.draw do
        topic :orders do
          partitions 10
          config "retention.ms" => 604_800_000
          config "cleanup.policy": "delete"
        end
      end

      topic = builder.find_topic(:orders)
      assert_equal(
        { "retention.ms": 604_800_000, "cleanup.policy": "delete" },
        topic.details
      )
    end
  end

  describe "#topic" do
    it "creates a new topic declaration" do
      declaration = builder.topic(:orders)
      assert_kind_of Karafka::Declaratives::Topic, declaration
      assert_equal "orders", declaration.name
    end

    it "returns the same declaration for the same name" do
      first = builder.topic(:orders)
      second = builder.topic(:orders)
      assert_same second, first
    end

    it "evaluates the block on the declaration" do
      builder.topic(:orders) do
        partitions 10
      end

      assert_equal 10, builder.find_topic(:orders).partitions
    end
  end

  describe "#topics" do
    it "returns only active topics" do
      builder.draw do
        topic :active_one do
          partitions 5
        end

        topic :inactive_one do
          active false
        end
      end

      topics = builder.topics
      assert_equal 1, topics.size
      assert_equal "active_one", topics.first.name
    end
  end

  describe "#defaults" do
    it "applies defaults to all topics" do
      builder.draw do
        defaults do
          partitions 5
          replication_factor 3
        end

        topic :orders
        topic :events
      end

      assert_equal 5, builder.find_topic(:orders).partitions
      assert_equal 3, builder.find_topic(:orders).replication_factor
      assert_equal 5, builder.find_topic(:events).partitions
      assert_equal 3, builder.find_topic(:events).replication_factor
    end

    it "allows topic-specific values to override defaults" do
      builder.draw do
        defaults do
          partitions 5
          replication_factor 3
        end

        topic :orders do
          partitions 10
        end

        topic :events
      end

      assert_equal 10, builder.find_topic(:orders).partitions
      assert_equal 3, builder.find_topic(:orders).replication_factor
      assert_equal 5, builder.find_topic(:events).partitions
    end

    it "applies default config details" do
      builder.draw do
        defaults do
          config "retention.ms" => 604_800_000
        end

        topic :orders
        topic :events do
          config "cleanup.policy" => "compact"
        end
      end

      assert_equal({ "retention.ms": 604_800_000 }, builder.find_topic(:orders).details)
      assert_equal 604_800_000, builder.find_topic(:events).details[:"retention.ms"]
      assert_equal "compact", builder.find_topic(:events).details[:"cleanup.policy"]
    end
  end

  describe "#find_topic" do
    it "returns nil for unknown topics" do
      assert_nil builder.find_topic(:unknown)
    end

    it "returns the topic if declared" do
      builder.topic(:orders)
      assert_kind_of Karafka::Declaratives::Topic, builder.find_topic(:orders)
    end
  end

  describe "#consumer_group" do
    it "declares a consumer group with its configs" do
      group = builder.consumer_group(:orders_app) do
        config "consumer.session.timeout.ms" => 60_000
      end

      assert_kind_of Karafka::Declaratives::Group, group
      assert_equal "orders_app", group.name
      assert_equal :consumer, group.type
      assert_equal({ "consumer.session.timeout.ms": 60_000 }, group.details)
    end

    it "is available in the draw block" do
      builder.draw do
        consumer_group :orders_app do
          config "consumer.session.timeout.ms" => 60_000
        end
      end

      assert_equal ["orders_app"], builder.groups.map(&:name)
    end

    it "adds to an earlier declaration of the same group" do
      builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }
      builder.consumer_group(:orders_app) { config "consumer.heartbeat.interval.ms" => 6_000 }

      assert_equal 1, builder.groups.size
      assert_equal 2, builder.groups.first.details.size
    end

    it "accepts the same value declared again" do
      builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }
      builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }

      assert_equal 1, builder.groups.size
    end

    context "when the same config is declared again with another value" do
      before do
        builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }
      end

      it "raises naming the config" do
        error = assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 50_000 }
        end

        assert_includes(
          error.message,
          "declaratives.groups.orders_app.details.consumer.session.timeout.ms"
        )
      end
    end

    context "when a conflicting declaration was rejected" do
      before do
        builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }

        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 50_000 }
        end
      end

      it "keeps the earlier declaration unchanged" do
        assert_equal({ "consumer.session.timeout.ms": 60_000 }, builder.groups.first.details)
        assert_empty builder.groups.first.conflicts
      end

      it "accepts the earlier value declared again" do
        builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }

        assert_equal 1, builder.groups.size
      end

      it "accepts other groups" do
        builder.consumer_group(:other_app) { config "consumer.session.timeout.ms" => 50_000 }

        assert_equal %w[orders_app other_app], builder.groups.map(&:name)
      end
    end

    context "when the declaration is rejected" do
      it "does not store it" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group("")
        end

        assert_empty builder.groups
      end
    end

    context "when the group was declared as a share group" do
      before { builder.share_group(:orders_app) }

      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group(:orders_app)
        end
      end
    end

    context "when a share group config is declared" do
      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group(:orders_app) { config "share.record.lock.duration.ms" => 1_000 }
        end
      end
    end

    context "when a Kafka Streams group config is declared" do
      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.consumer_group(:orders_app) { config "streams.num.standby.replicas" => 1 }
        end
      end
    end
  end

  describe "#bridge_group_configs" do
    let(:source) { Object.new }

    it "declares the group configs for the source" do
      group = builder.bridge_group_configs(source, :share, "jobs", ["share.record.lock.duration.ms" => 1_000])

      assert_equal :share, group.type
      assert_equal({ "share.record.lock.duration.ms": 1_000 }, group.details)
    end

    it "declares the configs of all the given routing calls at once" do
      group = builder.bridge_group_configs(
        source,
        :consumer,
        "orders_app",
        [{ "consumer.session.timeout.ms" => 60_000 }, { "consumer.heartbeat.interval.ms" => 6_000 }]
      )

      assert_equal 2, group.details.size
    end

    context "when the routing calls declare one config with different values" do
      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.bridge_group_configs(
            source,
            :consumer,
            "orders_app",
            [{ "consumer.session.timeout.ms" => 60_000 }, { "consumer.session.timeout.ms" => 1 }]
          )
        end

        assert_empty builder.groups
      end
    end

    context "when the declaratives draw declares another value" do
      before { builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 } }

      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.bridge_group_configs(source, :consumer, "orders_app", ["consumer.session.timeout.ms" => 1])
        end
      end
    end
  end

  describe "#forget_group_configs" do
    let(:source) { Object.new }

    before do
      builder.consumer_group(:orders_app) { config "consumer.session.timeout.ms" => 60_000 }
      builder.bridge_group_configs(source, :consumer, "orders_app", ["consumer.heartbeat.interval.ms" => 6_000])
      builder.bridge_group_configs(source, :consumer, "routed_app", ["consumer.heartbeat.interval.ms" => 6_000])
      builder.bridge_group_configs(Object.new, :consumer, "other_app", ["consumer.heartbeat.interval.ms" => 6_000])
      builder.forget_group_configs(source)
    end

    it "removes the configs of the source and the groups only it declared" do
      assert_equal %w[orders_app other_app], builder.groups.map(&:name)
      assert_equal({ "consumer.session.timeout.ms": 60_000 }, builder.groups.first.details)
    end
  end

  describe "#share_group" do
    it "declares a share group with its configs" do
      group = builder.share_group(:jobs) do
        config "share.record.lock.duration.ms" => 60_000
      end

      assert_equal :share, group.type
      assert_equal({ "share.record.lock.duration.ms": 60_000 }, group.details)
    end

    context "when a consumer group config is declared" do
      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.share_group(:jobs) { config "consumer.session.timeout.ms" => 60_000 }
        end
      end
    end

    context "when the group was declared as a consumer group" do
      before { builder.consumer_group(:jobs) }

      it "raises" do
        assert_raises(Karafka::Errors::InvalidConfigurationError) do
          builder.share_group(:jobs)
        end
      end
    end
  end

  describe "#groups" do
    it "returns no groups by default" do
      assert_empty builder.groups
    end

    it "returns consumer groups and share groups" do
      builder.consumer_group(:orders_app)
      builder.share_group(:jobs)

      assert_equal %i[consumer share], builder.groups.map(&:type)
    end
  end

  describe "#repository" do
    it "returns the repository instance" do
      assert_kind_of Karafka::Declaratives::Repository, builder.repository
    end
  end
end
