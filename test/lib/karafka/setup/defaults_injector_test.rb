# frozen_string_literal: true

describe_current do
  let(:injector) { described_class }

  let(:kafka_config) { {} }

  describe "#managed_keys" do
    it "returns a set with managed keys" do
      assert_kind_of Set, injector.managed_keys
      refute_empty injector.managed_keys
    end

    it "includes statistics.unassigned.include" do
      assert_includes injector.managed_keys, :"statistics.unassigned.include"
    end
  end

  describe "scope injectors" do
    it "builds the consumer-group injector on the core Configurable::Injector" do
      assert_includes described_class::ConsumerGroup.ancestors, Karafka::Core::Configurable::Injector
    end

    it "builds the producer injector on the core Configurable::Injector" do
      assert_includes described_class::Producer.ancestors, Karafka::Core::Configurable::Injector
    end

    it "builds the share-group injector on the core Configurable::Injector" do
      assert_includes described_class::ShareGroup.ancestors, Karafka::Core::Configurable::Injector
    end
  end

  describe "#consumer_group vs #consumer legacy alias" do
    let(:via_canonical) { {} }
    let(:via_legacy) { {} }

    it "expect the legacy alias to produce the same defaults as the canonical method" do
      injector.consumer_group(via_canonical)
      injector.consumer(via_legacy)

      assert_equal via_canonical, via_legacy
    end
  end

  describe "#share_group" do
    let(:share_kafka_config) { {} }

    before { injector.share_group(share_kafka_config) }

    it "adds the mode-agnostic defaults" do
      expected = {
        "statistics.interval.ms": 5_000,
        "client.software.name": "karafka",
        "socket.nagle.disable": true
      }

      assert_equal expected, share_kafka_config.slice(*expected.keys)
    end

    it "does not add the consumer-group only max.poll.interval.ms" do
      refute_includes share_kafka_config, :"max.poll.interval.ms"
    end

    context "when not in production environment" do
      let(:non_production_config) do
        { "bootstrap.servers": "127.0.0.1:9092", "group.id": SecureRandom.hex(6) }
      end

      before do
        Karafka::App.env.stubs(:production?).returns(false)
        injector.share_group(non_production_config)
      end

      it "adds the non-production metadata refresh interval" do
        assert_equal 5_000, non_production_config[:"topic.metadata.refresh.interval.ms"]
      end

      it "does not add allow.auto.create.topics" do
        refute_includes non_production_config, :"allow.auto.create.topics"
      end

      it "expect librdkafka to build a share consumer with these defaults" do
        consumer = Rdkafka::Config.new(non_production_config).share_consumer

        assert_kind_of Rdkafka::ShareConsumer, consumer
      ensure
        consumer&.close
      end
    end
  end

  describe "#consumer" do
    context "when in production environment" do
      before do
        Karafka::App.env.stubs(:production?).returns(true)
        injector.consumer(kafka_config)
      end

      it "adds only consumer kafka defaults" do
        expected = {
          "statistics.interval.ms": 5_000,
          "client.software.name": "karafka",
          "max.poll.interval.ms": 300_000,
          "socket.nagle.disable": true,
          "client.software.version": [
            "v#{Karafka::VERSION}",
            "rdkafka-ruby-v#{Rdkafka::VERSION}",
            "librdkafka-v#{Rdkafka::LIBRDKAFKA_VERSION}"
          ].join("-")
        }

        assert_equal expected, kafka_config.slice(*expected.keys)
      end

      it "does not add consumer kafka non-production defaults" do
        {
          "allow.auto.create.topics": "true",
          "topic.metadata.refresh.interval.ms": 5_000
        }.each { |key, value| refute_equal value, kafka_config[key] }
      end
    end

    context "when not in production environment" do
      before do
        Karafka::App.env.stubs(:production?).returns(false)
        injector.consumer(kafka_config)
      end

      it "adds both consumer kafka defaults and non-production defaults" do
        expected = {
          "statistics.interval.ms": 5_000,
          "client.software.name": "karafka",
          "max.poll.interval.ms": 300_000,
          "socket.nagle.disable": true,
          "client.software.version": [
            "v#{Karafka::VERSION}",
            "rdkafka-ruby-v#{Rdkafka::VERSION}",
            "librdkafka-v#{Rdkafka::LIBRDKAFKA_VERSION}"
          ].join("-"),
          "allow.auto.create.topics": "true",
          "topic.metadata.refresh.interval.ms": 5_000
        }

        assert_equal expected, kafka_config.slice(*expected.keys)
      end
    end

    context "when defaults are already present in kafka_config" do
      let(:kafka_config) do
        {
          "statistics.interval.ms": 10_000,
          "client.software.name": "custom_name",
          "max.poll.interval.ms": 200_000,
          "client.software.version": "custom_version",
          "allow.auto.create.topics": "false",
          "topic.metadata.refresh.interval.ms": 10_000
        }
      end

      before do
        Karafka::App.env.stubs(:production?).returns(false)
        injector.consumer(kafka_config)
      end

      it "does not overwrite existing settings" do
        assert_equal(
          {
            "statistics.interval.ms": 10_000,
            "client.software.name": "custom_name",
            "max.poll.interval.ms": 200_000,
            "client.software.version": "custom_version",
            "allow.auto.create.topics": "false",
            "topic.metadata.refresh.interval.ms": 10_000,
            "socket.nagle.disable": true
          },
          kafka_config
        )
      end
    end
  end

  describe "#producer" do
    context "when in production environment" do
      before do
        Karafka::App.env.stubs(:production?).returns(true)
        injector.producer(kafka_config)
      end

      it "does not add any producer kafka defaults" do
        assert_empty kafka_config
      end
    end

    context "when not in production environment" do
      before do
        Karafka::App.env.stubs(:production?).returns(false)
        injector.producer(kafka_config)
      end

      it "adds producer kafka non-production defaults" do
        expected = {
          "allow.auto.create.topics": "true",
          "topic.metadata.refresh.interval.ms": 5_000,
          "socket.nagle.disable": true
        }

        assert_equal expected, kafka_config.slice(*expected.keys)
      end
    end

    context "when defaults are already present in kafka_config" do
      let(:kafka_config) do
        {
          "allow.auto.create.topics": "false",
          "topic.metadata.refresh.interval.ms": 10_000
        }
      end

      before do
        Karafka::App.env.stubs(:production?).returns(false)
        injector.producer(kafka_config)
      end

      it "does not overwrite existing settings" do
        assert_equal(
          {
            "allow.auto.create.topics": "false",
            "topic.metadata.refresh.interval.ms": 10_000,
            "socket.nagle.disable": true
          },
          kafka_config
        )
      end
    end
  end
end
