# frozen_string_literal: true

describe_current do
  let(:replacer) { described_class.new }

  let(:kafka) { Karafka::App.config.kafka.dup }
  let(:logger) { Karafka::App.config.logger }
  let(:original_nodes) { Karafka::App.config.swarm.nodes }

  let(:old_producer) do
    WaterDrop::Producer.new do |p_config|
      p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
      p_config.logger = logger
    end
  end

  after do
    old_producer.close
  rescue
    nil
  end

  describe "#call" do
    let(:new_producer) { replacer.call(old_producer, kafka, logger, 1) }

    after do
      new_producer.close
    rescue
      nil
    end

    it "expect to return a WaterDrop::Producer" do
      assert_kind_of WaterDrop::Producer, new_producer
    end

    it "expect to assign a new unique id" do
      refute_equal old_producer.id, new_producer.id
    end

    it "expect to use the provided logger" do
      assert_equal logger, new_producer.config.logger
    end

    context "when old producer has custom max_payload_size" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.logger = logger
          p_config.max_payload_size = 999
        end
      end

      it "expect to inherit max_payload_size" do
        assert_equal 999, new_producer.config.max_payload_size
      end
    end

    context "when old producer has custom max_wait_timeout" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.logger = logger
          p_config.max_wait_timeout = 30_000
        end
      end

      it "expect to inherit max_wait_timeout" do
        assert_equal 30_000, new_producer.config.max_wait_timeout
      end
    end

    context "when old producer has idempotent kafka settings" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.kafka[:"enable.idempotence"] = true
          p_config.logger = logger
          p_config.reload_on_idempotent_fatal_error = true
          p_config.wait_backoff_on_idempotent_fatal_error = 500
          p_config.max_attempts_on_idempotent_fatal_error = 5
        end
      end

      it "expect to preserve enable.idempotence in kafka config" do
        assert_same true, new_producer.config.kafka[:"enable.idempotence"]
      end

      it "expect new producer to report as idempotent" do
        assert_same true, new_producer.idempotent?
      end

      it "expect to inherit reload_on_idempotent_fatal_error" do
        assert_same true, new_producer.config.reload_on_idempotent_fatal_error
      end

      it "expect to inherit wait_backoff_on_idempotent_fatal_error" do
        assert_equal 500, new_producer.config.wait_backoff_on_idempotent_fatal_error
      end

      it "expect to inherit max_attempts_on_idempotent_fatal_error" do
        assert_equal 5, new_producer.config.max_attempts_on_idempotent_fatal_error
      end
    end

    context "when old producer has producer-specific kafka settings not in app config" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.kafka[:"enable.idempotence"] = true
          p_config.kafka[:"compression.type"] = "snappy"
          p_config.logger = logger
        end
      end

      it "expect to preserve all producer-specific kafka settings" do
        assert_same true, new_producer.config.kafka[:"enable.idempotence"]
        assert_equal "snappy", new_producer.config.kafka[:"compression.type"]
      end

      it "expect to keep app-level kafka settings" do
        refute_nil new_producer.config.kafka[:"bootstrap.servers"]
      end
    end

    context "when app kafka config and old producer kafka config share a key" do
      it "expect app-level value to take precedence" do
        bootstrap = new_producer.config.kafka[:"bootstrap.servers"]
        assert_equal kafka[:"bootstrap.servers"], bootstrap
      end
    end

    context "when old producer has a transactional.id" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.kafka[:"transactional.id"] = "app-tx"
          p_config.logger = logger
        end
      end

      before do
        original_nodes
        Karafka::App.config.swarm.nodes = nodes
      end

      after { Karafka::App.config.swarm.nodes = original_nodes }

      context "when there are many nodes" do
        let(:nodes) { 3 }

        it "expect to suffix it with the node id" do
          assert_equal "app-tx_1", new_producer.config.kafka[:"transactional.id"]
        end

        it "expect to keep the old producer transactional.id unchanged" do
          new_producer
          assert_equal "app-tx", old_producer.config.kafka[:"transactional.id"]
        end
      end

      context "when there is one node" do
        let(:nodes) { 1 }

        it "expect to keep it unchanged" do
          assert_equal "app-tx", new_producer.config.kafka[:"transactional.id"]
        end
      end
    end

    context "when old producer has no transactional.id" do
      before do
        original_nodes
        Karafka::App.config.swarm.nodes = 3
      end

      after { Karafka::App.config.swarm.nodes = original_nodes }

      it "expect not to set it" do
        assert_same false, new_producer.config.kafka.key?(:"transactional.id")
      end
    end

    context "when old producer has custom oauth settings" do
      let(:token_provider) do
        Class.new do
          def on_oauthbearer_token_refresh(_)
            "token"
          end
        end.new
      end

      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.logger = logger
          p_config.oauth.token_provider_listener = token_provider
        end
      end

      it "expect to inherit oauth token_provider_listener" do
        assert_equal token_provider, new_producer.config.oauth.token_provider_listener
      end
    end

    context "when old producer has custom polling settings" do
      let(:old_producer) do
        WaterDrop::Producer.new do |p_config|
          p_config.kafka = Karafka::Setup::AttributesMap.producer(kafka.dup)
          p_config.logger = logger
          p_config.polling.mode = :fd
          p_config.polling.fd.max_time = 200
          p_config.polling.fd.periodic_poll_interval = 2_000
        end
      end

      it "expect to inherit polling mode" do
        assert_equal :fd, new_producer.config.polling.mode
      end

      it "expect to inherit polling fd max_time" do
        assert_equal 200, new_producer.config.polling.fd.max_time
      end

      it "expect to inherit polling fd periodic_poll_interval" do
        assert_equal 2_000, new_producer.config.polling.fd.periodic_poll_interval
      end
    end
  end
end
