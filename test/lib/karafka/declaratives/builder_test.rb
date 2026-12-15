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

    it "raises on invalid partitions" do
      assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.topic(:orders) { partitions 0 }
      end
    end

    it "raises on invalid replication factor" do
      assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.topic(:orders) { replication_factor "3" }
      end
    end

    it "raises on details with non-symbol keys" do
      assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.topic(:orders) { self.details = { "retention.ms" => 1 } }
      end
    end

    it "raises on empty bootstrap servers" do
      assert_raises(Karafka::Errors::InvalidConfigurationError) do
        builder.topic(:orders) { bootstrap_servers "" }
      end
    end

    it "raises on invalid values coming from defaults" do
      builder.defaults { partitions 0 }

      assert_raises(Karafka::Errors::InvalidConfigurationError) { builder.topic(:orders) }
    end

    it "raises on invalid replication factor coming from defaults" do
      builder.defaults { replication_factor 0 }

      assert_raises(Karafka::Errors::InvalidConfigurationError) { builder.topic(:orders) }
    end

    it "raises on details with non-symbol keys coming from defaults" do
      builder.defaults { self.details = { "retention.ms" => 1 } }

      assert_raises(Karafka::Errors::InvalidConfigurationError) { builder.topic(:orders) }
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

  describe "#repository" do
    it "returns the repository instance" do
      assert_kind_of Karafka::Declaratives::Repository, builder.repository
    end
  end
end
