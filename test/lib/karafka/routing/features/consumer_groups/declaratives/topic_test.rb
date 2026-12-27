# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  describe "#declaratives" do
    context "when we use declaratives without any arguments without config exec" do
      it { assert_same true, topic.declaratives.active? }
      it { assert_equal 1, topic.declaratives.partitions }
      it { assert_equal 1, topic.declaratives.replication_factor }
      it { assert_equal({}, topic.declaratives.details) }
    end

    context "when we use declaratives with custom number of partitions" do
      before { topic.config(partitions: 5) }

      it { assert_equal 5, topic.declaratives.partitions }
    end

    context "when we use declaratives with custom replication factor" do
      before { topic.config(replication_factor: 5) }

      it { assert_equal 5, topic.declaratives.replication_factor }
    end

    context "when we use declaratives with other custom settings" do
      before { topic.config("cleanup.policy": "compact") }

      it { assert_equal "compact", topic.declaratives.details[:"cleanup.policy"] }
    end
  end

  describe "#declaratives?" do
    it "expect to always be active" do
      assert_same true, topic.declaratives?
    end
  end

  describe "#to_h" do
    it { assert_equal topic.declaratives.to_h, topic.to_h[:declaratives] }

    context "with custom config" do
      before { topic.config(partitions: 10, replication_factor: 3) }

      it "includes declaratives hash in to_h output" do
        assert_equal(
          { active: true, partitions: 10, replication_factor: 3, details: {} },
          topic.to_h[:declaratives]
        )
      end
    end
  end

  describe "repository integration" do
    context "when config is called" do
      before { topic.config(partitions: 5, replication_factor: 3) }

      it "registers the topic in the declaratives repository" do
        declaration = Karafka::App.declaratives.find_topic(topic.name)
        refute_nil declaration
        assert_equal 5, declaration.partitions
        assert_equal 3, declaration.replication_factor
      end

      it "returns the same object via topic.declaratives" do
        declaration = Karafka::App.declaratives.find_topic(topic.name)
        assert_same declaration, topic.declaratives
      end
    end

    context "when config has details" do
      before { topic.config("cleanup.policy": "compact", partitions: 10) }

      it "stores config details on the declaration" do
        declaration = Karafka::App.declaratives.find_topic(topic.name)
        assert_equal({ "cleanup.policy": "compact" }, declaration.details)
        assert_equal 10, declaration.partitions
      end
    end

    context "when config sets active to false" do
      before { topic.config(active: false) }

      it "creates an inactive declaration" do
        declaration = Karafka::App.declaratives.find_topic(topic.name)
        assert_same false, declaration.active?
      end

      it "is not included in active topics" do
        assert_empty Karafka::App.declaratives.topics
      end
    end
  end

  describe "bootstrap_servers propagation" do
    context "when routing topic has bootstrap.servers in kafka config" do
      let(:topic) do
        build(:routing_topic, kafka: { "bootstrap.servers": "kafka1:9092" }).tap do |topic|
          topic.singleton_class.prepend described_class
        end
      end

      before { topic.config(partitions: 3) }

      it "sets bootstrap_servers on the declaration" do
        assert_equal "kafka1:9092", topic.declaratives.bootstrap_servers
      end
    end

    context "when routing topic has no bootstrap.servers" do
      before { topic.config(partitions: 3) }

      it "leaves bootstrap_servers as nil" do
        assert_nil topic.declaratives.bootstrap_servers
      end
    end

    context "when declaration already has bootstrap_servers set" do
      let(:topic) do
        build(:routing_topic, kafka: { "bootstrap.servers": "kafka2:9092" }).tap do |topic|
          topic.singleton_class.prepend described_class
        end
      end

      before do
        declaration = Karafka::App.declaratives.repository.find_or_create(topic.name)
        declaration.bootstrap_servers = "kafka1:9092"
        topic.config(partitions: 3)
      end

      it "does not overwrite existing bootstrap_servers" do
        assert_equal "kafka1:9092", topic.declaratives.bootstrap_servers
      end
    end
  end

  describe "||= semantics (first call wins)" do
    before { topic.config(partitions: 5) }

    it "ignores subsequent config calls" do
      topic.config(partitions: 99)
      assert_equal 5, topic.declaratives.partitions
    end
  end
end
