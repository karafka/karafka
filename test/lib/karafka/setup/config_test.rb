# frozen_string_literal: true

describe_current do
  let(:config_class) { described_class }

  # Ensure License constant is removed before each test to prevent test pollution
  # This is critical because other tests (like licenser_test) may define License constants
  # and with random test order, those constants may leak into these tests
  before do
    Karafka.send(:remove_const, :License) if Karafka.const_defined?(:License)
  end

  describe "#setup" do
    it "yields once with arguments" do
      yielded = []

      config_class.setup { |*args| yielded << args }

      assert_equal 1, yielded.size
      refute_empty yielded.first
    end

    context "when it comes to the assignments tracker" do
      let(:tracker) { Karafka::Instrumentation::AssignmentsTracker.instance }
      let(:subscription_group) { build(:routing_subscription_group) }
      let(:topic) { subscription_group.topics.first }
      let(:tpl) do
        Rdkafka::Consumer::TopicPartitionList.new.tap { |list| list.add_topic(topic.name, [1]) }
      end
      let(:event) { { subscription_group: subscription_group, tpl: tpl } }

      before do
        tracker.clear
        config_class.setup
        tracker.on_rebalance_partitions_assigned(event)
      end

      after { tracker.clear }

      it "expect not to pass it the rebalances published on the monitor" do
        Karafka.monitor.instrument("rebalance.partitions_assigned", event)

        assert_equal({ topic => [1] }, tracker.current)
        assert_equal 1, tracker.generation(topic, 1)
      end

      it "expect to pass it the client resets" do
        Karafka.monitor.instrument("client.reset", event)

        assert_empty tracker.current
      end

      it "expect to pass it the events polls, so it notices a lost assignment" do
        client = stub(assignment_lost?: true)

        Karafka.monitor.instrument("client.events_poll", event.merge(caller: client))

        assert_empty tracker.current
      end
    end
  end

  describe "#validate!" do
    let(:invalid_configure) do
      lambda do
        Karafka::App.setup do |config|
          config.client_id = nil
        end
      end
    end

    let(:valid_configure) do
      lambda do
        Karafka::App.setup do |config|
          config.client_id = rand(100).to_s
        end
      end
    end

    after { valid_configure.call }

    context "when configuration has errors" do
      let(:error_class) { Karafka::Errors::InvalidConfigurationError }
      let(:error_message) do
        { "config.client_id": "must be a string with a Kafka accepted format" }.to_s
      end

      it "raise InvalidConfigurationError exception" do
        error = assert_raises(error_class) { invalid_configure.call }

        assert_equal error_message, error.message
      end
    end

    context "when configuration is valid" do
      it "not raise InvalidConfigurationError exception" do
        valid_configure.call
      end
    end
  end

  describe "kafka config defaults" do
    let(:defaults) { Karafka::App.config.kafka }

    let(:expected_defaults) do
      {
        "allow.auto.create.topics": "true",
        "bootstrap.servers": "127.0.0.1:9092",
        "statistics.interval.ms": 5_000,
        "topic.metadata.refresh.interval.ms": 5_000,
        "max.poll.interval.ms": 300_000,
        "client.software.name": "karafka",
        "socket.nagle.disable": true,
        "client.software.version": [
          "v#{Karafka::VERSION}",
          "rdkafka-ruby-v#{Rdkafka::VERSION}",
          "librdkafka-v#{Rdkafka::LIBRDKAFKA_VERSION}"
        ].join("-")
      }
    end

    it "expect to have correct values after enrichment" do
      Karafka::Setup::DefaultsInjector.consumer(defaults)

      assert_equal expected_defaults, defaults
    end
  end

  describe "pause configuration backwards compatibility" do
    let(:config) { Karafka::App.config }

    before do
      Karafka::App.setup do |c|
        # Reset max_timeout first to ensure timeout <= max_timeout constraint is never violated
        c.pause.max_timeout = 30_000
        c.pause.timeout = 1_000
        c.pause.with_exponential_backoff = true
      end
    end

    after do
      Karafka::App.setup do |c|
        # Reset max_timeout first to ensure timeout <= max_timeout constraint is never violated
        c.pause.max_timeout = 30_000
        c.pause.timeout = 1_000
        c.pause.with_exponential_backoff = true
      end
    end

    context "when using new nested API" do
      it "allows setting pause.timeout" do
        Karafka::App.setup do |c|
          c.pause.timeout = 2_000
        end

        assert_equal 2_000, config.pause.timeout
      end

      it "allows setting pause.max_timeout" do
        Karafka::App.setup do |c|
          c.pause.max_timeout = 5_000
        end

        assert_equal 5_000, config.pause.max_timeout
      end

      it "allows setting pause.with_exponential_backoff" do
        Karafka::App.setup do |c|
          c.pause.with_exponential_backoff = false
        end

        assert_same false, config.pause.with_exponential_backoff
      end
    end
  end

  describe "producer configuration block" do
    let(:config) { Karafka::App.config }

    let(:original_producer) { Karafka::App.config.producer }

    # Each test gets its own producer, so the shared test producer is not altered or replaced
    before do
      original_producer
      Karafka::App.config.producer = nil
    end

    after do
      Karafka::App.config.producer&.close
      Karafka::App.config.producer = original_producer

      Karafka::App.setup do |c|
        c.kafka = { "bootstrap.servers": "127.0.0.1:9092" }
      end
    end

    context "when producer block is provided" do
      it "executes the block with producer config after setup" do
        received_config = nil

        Karafka::App.setup do |c|
          c.producer do |producer_config|
            received_config = producer_config
          end
        end

        refute_nil received_config
        assert_respond_to received_config, :kafka
        assert_respond_to received_config, :logger
      end

      it "allows customizing producer kafka settings" do
        Karafka::App.setup do |c|
          c.producer do |producer_config|
            producer_config.kafka[:"compression.type"] = "snappy"
            producer_config.kafka[:"linger.ms"] = 10
          end
        end

        assert_equal "snappy", config.producer.config.kafka[:"compression.type"]
        assert_equal 10, config.producer.config.kafka[:"linger.ms"]
      end

      it "allows adding middleware to producer" do
        test_middleware = Class.new do
          def call(message)
            message
          end
        end

        Karafka::App.setup do |c|
          c.producer do |producer_config|
            producer_config.middleware.append(test_middleware.new)
          end
        end

        result = config.producer.middleware.run({ topic: "test" })
        assert_kind_of Hash, result
      end
    end

    context "when producer block is not provided" do
      it "creates default producer without errors" do
        Karafka::App.setup do |c|
          c.kafka = { "bootstrap.servers": "127.0.0.1:9092" }
        end

        refute_nil config.producer
      end
    end

    context "when custom producer is set via assignment" do
      it "preserves custom producer assignment" do
        custom_producer = WaterDrop::Producer.new do |c|
          c.kafka = { "bootstrap.servers": "custom.server:9092" }
        end

        Karafka::App.setup do |c|
          c.producer = custom_producer
        end

        assert_equal custom_producer, config.producer
      end
    end

    context "when both custom producer and configuration block are used" do
      it "applies block to custom producer" do
        custom_producer = WaterDrop::Producer.new do |c|
          c.kafka = { "bootstrap.servers": "custom.server:9092" }
        end

        Karafka::App.setup do |c|
          c.producer = custom_producer

          c.producer do |producer_config|
            producer_config.kafka[:"compression.type"] = "gzip"
          end
        end

        assert_equal custom_producer, config.producer
        assert_equal "gzip", config.producer.config.kafka[:"compression.type"]
      end
    end
  end
end
