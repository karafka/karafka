# frozen_string_literal: true

describe_current do
  let(:listener) { described_class.new }

  let(:event) { Karafka::Core::Monitoring::Event.new(rand.to_s, payload) }
  let(:topic_name) { rand.to_s }
  let(:server_id) { Karafka::Server.id }
  let(:client_id) { rand.to_s }

  let(:subscription_group) do
    create(:routing_subscription_group)
  end

  let(:logs) { Hash.new { |hash, level| hash[level] = [] } }

  let(:topic) do
    topic = build(:routing_topic, name: topic_name)
    topic.subscription_group = subscription_group
    topic
  end

  before do
    Karafka::Server.listeners = []
    Karafka::Server.workers = stub(stopped?: true, alive: [], terminate: nil)
      .responds_like_instance_of(Karafka::Processing::WorkersPool)

    %i[debug info warn error fatal].each do |level|
      Karafka.logger.stubs(level).with { |*args| logs[level] << args }
    end

    trigger
  end

  describe "#on_connection_listener_fetch_loop" do
    let(:trigger) { listener.on_connection_listener_fetch_loop(event) }

    let(:connection_listener) do
      stub(id: "id").responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
    end
    let(:payload) { { caller: connection_listener, time: 2 } }
    let(:log_message) { "[id] Polling messages..." }

    it "expect logger to log proper message" do
      assert_includes logs[:debug], [log_message]
    end

    context "when log_polling is off" do
      let(:listener) { described_class.new(log_polling: false) }

      it "expect logger not to log" do
        refute_includes logs[:debug], [log_message]
      end
    end
  end

  describe "#on_connection_listener_fetch_loop_received" do
    let(:trigger) { listener.on_connection_listener_fetch_loop_received(event) }

    let(:connection_listener) do
      stub(id: "id").responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
    end

    context "when there are no messages polled" do
      let(:payload) { { caller: connection_listener, messages_buffer: [], time: 2 } }
      let(:log_message) { "[id] Polled 0 messages in 2ms" }

      it "expect logger to log proper message via debug level" do
        assert_includes logs[:debug], [log_message]
      end
    end

    context "when there were messages polled" do
      let(:payload) { { caller: connection_listener, messages_buffer: Array.new(5), time: 2 } }
      let(:log_message) { "[id] Polled 5 messages in 2ms" }

      it "expect logger to log proper message via info level" do
        assert_includes logs[:info], [log_message]
      end
    end

    context "when log_polling is off" do
      let(:listener) { described_class.new(log_polling: false) }

      let(:payload) { { caller: connection_listener, messages_buffer: [], time: 2 } }
      let(:log_message) { "[id] Polled 0 messages in 2ms" }

      it "expect logger not to log" do
        refute_includes logs[:debug], [log_message]
      end
    end
  end

  describe "#on_connection_listener_shutdown_skipped" do
    let(:trigger) { listener.on_connection_listener_shutdown_skipped(event) }

    let(:connection_listener) do
      stub(id: "id").responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
    end

    let(:payload) do
      {
        caller: Karafka::Server,
        listener: connection_listener,
        subscription_group: subscription_group
      }
    end

    let(:log_message) do
      "Listener id for #{subscription_group.name} is still running after termination, " \
        "its client will not be shut down"
    end

    it "expect logger to log on warn" do
      assert_includes logs[:warn], [log_message]
    end
  end

  describe "#on_worker_process" do
    let(:trigger) { listener.on_worker_process(event) }

    let(:job) { Karafka::Processing::ConsumerGroups::Jobs::Shutdown.new(executor) }
    let(:executor) { build(:processing_executor) }
    let(:payload) { { job: job } }

    it { refute_empty logs[:info] }
  end

  describe "#on_worker_processed" do
    let(:trigger) { listener.on_worker_processed(event) }

    let(:job) { Karafka::Processing::ConsumerGroups::Jobs::Shutdown.new(executor) }
    let(:executor) { build(:processing_executor) }
    let(:payload) { { job: job, time: 2 } }

    it { refute_empty logs[:info] }
  end

  describe "#on_worker_scaling_up" do
    let(:trigger) { listener.on_worker_scaling_up(event) }

    let(:payload) { { from: 2, to: 5, workers_pool: nil } }
    let(:log_message) { "Workers pool scaled up from 2 to 5 workers" }

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_worker_scaling_down" do
    let(:trigger) { listener.on_worker_scaling_down(event) }

    let(:payload) { { from: 5, to: 2, workers_pool: nil } }
    let(:log_message) { "Workers pool scaling down from 5 to 2 workers" }

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_client_pause" do
    context "when pausing offset is provided" do
      let(:trigger) { listener.on_client_pause(event) }

      let(:client) do
        stub(id: SecureRandom.hex(6))
          .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
      end
      let(:log_message) do
        "[#{client.id}] Pausing on topic Topic-0 on offset 12"
      end
      let(:payload) do
        {
          caller: client,
          topic: "Topic",
          partition: 0,
          offset: 12
        }
      end

      it { assert_includes logs[:info], [log_message] }
    end

    context "when pausing offset is not provided (consecutive)" do
      let(:trigger) { listener.on_client_pause(event) }

      let(:client) do
        stub(id: SecureRandom.hex(6))
          .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
      end
      let(:log_message) do
        "[#{client.id}] Pausing on topic Topic-0 on the consecutive offset"
      end
      let(:payload) do
        {
          caller: client,
          topic: "Topic",
          partition: 0,
          offset: nil
        }
      end

      it { assert_includes logs[:info], [log_message] }
    end
  end

  describe "#on_client_resume" do
    let(:trigger) { listener.on_client_resume(event) }

    let(:client) do
      stub(id: SecureRandom.hex(6))
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end
    let(:log_message) do
      "[#{client.id}] Resuming on topic Topic-0"
    end
    let(:payload) do
      {
        caller: client,
        topic: "Topic",
        partition: 0
      }
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_client_topics_unknown" do
    let(:trigger) { listener.on_client_topics_unknown(event) }

    let(:client) do
      stub(id: SecureRandom.hex(6))
        .responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
    end
    let(:log_message) { "[#{client.id}] Topic Topic does not exist yet. Waiting for it to be created." }
    let(:payload) do
      {
        caller: client,
        topic: "Topic"
      }
    end

    it { assert_includes logs[:info], [log_message] }

    context "when topic name is not known" do
      let(:log_message) { "[#{client.id}] Topic unknown does not exist yet. Waiting for it to be created." }
      let(:payload) { { caller: client, topic: nil } }

      it { assert_includes logs[:info], [log_message] }
    end
  end

  describe "#on_consumer_consuming_retry" do
    let(:trigger) { listener.on_consumer_consuming_retry(event) }

    let(:consumer) { Class.new(Karafka::BaseConsumer).new }
    let(:log_message) do
      <<~MSG.tr("\n", " ").strip
        [#{consumer.id}] Retrying of #{consumer.class} after 100 ms on topic Topic-0 from offset 12
      MSG
    end
    let(:payload) do
      {
        caller: consumer,
        topic: "Topic",
        partition: 0,
        offset: 12,
        timeout: 100
      }
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_consumer_consuming_seek" do
    let(:trigger) { listener.on_consumer_consuming_seek(event) }

    let(:consumer) { Class.new(Karafka::BaseConsumer).new }
    let(:kafka_message) { create(:messages_message) }
    let(:log_message) do
      <<~MSG.tr("\n", " ").strip
        [#{consumer.id}] Seeking from #{consumer.class}
        on topic Topic-0 to offset #{kafka_message.offset}
      MSG
    end
    let(:payload) do
      {
        caller: consumer,
        topic: "Topic",
        partition: 0,
        message: kafka_message
      }
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_process_notice_signal" do
    let(:trigger) { listener.on_process_notice_signal(event) }

    let(:payload) { { signal: :SIGTTIN } }
    let(:log_message) { "[#{server_id}] Received #{event[:signal]} system signal" }

    it "expect logger to log proper message" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_app_running" do
    let(:trigger) { listener.on_app_running(event) }

    let(:payload) { { server_id: server_id } }
    let(:log_message) { "[#{server_id}] Running Karafka #{Karafka::VERSION} server" }

    it "expect logger to log server running" do
      # We had to add at least once as it runs in a separate thread and can interact
      # with other specs - this is a cheap workaround
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_app_quieting" do
    let(:trigger) { listener.on_app_quieting(event) }

    let(:payload) { { server_id: server_id } }
    let(:log_message) { "[#{server_id}] Switching to quiet mode. New messages will not be processed" }

    it "expect logger to log server quiet" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_app_quiet" do
    let(:trigger) { listener.on_app_quiet(event) }

    let(:payload) { { server_id: server_id } }
    let(:log_message) { "[#{server_id}] Reached quiet mode. No messages will be processed anymore" }

    it "expect logger to log server quiet" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_app_stopping" do
    let(:trigger) { listener.on_app_stopping(event) }

    let(:payload) { { server_id: server_id } }
    let(:log_message) { "[#{server_id}] Stopping Karafka server" }

    it "expect logger to log server stop" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_app_stopped" do
    let(:trigger) { listener.on_app_stopped(event) }

    let(:payload) { { server_id: server_id } }
    let(:log_message) { "[#{server_id}] Stopped Karafka server" }

    it "expect logger to log server stopped" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_routing_pattern_incompatible" do
    let(:trigger) { listener.on_routing_pattern_incompatible(event) }

    let(:pattern_name) { rand.to_s }
    let(:regexp) { /bad-\d/ }
    let(:pattern) { stub(name: pattern_name, regexp: regexp) }

    let(:payload) do
      {
        caller: listener,
        pattern: pattern,
        subscription_group: subscription_group,
        protocol: :classic,
        findings: [{ syntax: '\d', suggestion: "[0-9]" }]
      }
    end

    let(:log_message) do
      "Pattern #{pattern_name} #{regexp.inspect} in consumer group " \
        "#{subscription_group.group.name} may be read differently by the libc of this host: " \
        '\d (use [0-9])'
    end

    it "expect logger to log on warn" do
      assert_includes logs[:warn], [log_message]
    end

    context "when the group uses the consumer protocol" do
      let(:payload) do
        {
          caller: listener,
          pattern: pattern,
          subscription_group: subscription_group,
          protocol: :consumer,
          findings: [{ syntax: '\Z', suggestion: "$" }]
        }
      end

      let(:log_message) do
        "Pattern #{pattern_name} #{regexp.inspect} in consumer group " \
          "#{subscription_group.group.name} may be read differently by RE2/J on the broker: " \
          '\Z (use $)'
      end

      it "expect logger to name the broker engine" do
        assert_includes logs[:warn], [log_message]
      end
    end

    context "when a finding has no simple safe form" do
      let(:payload) do
        {
          caller: listener,
          pattern: pattern,
          subscription_group: subscription_group,
          protocol: :classic,
          findings: [{ syntax: "(?=", suggestion: nil }]
        }
      end

      let(:log_message) do
        "Pattern #{pattern_name} #{regexp.inspect} in consumer group " \
          "#{subscription_group.group.name} may be read differently by the libc of this host: " \
          "(?= (no simple safe form)"
      end

      it "expect logger to say there is no simple safe form" do
        assert_includes logs[:warn], [log_message]
      end
    end

    context "when there is more than one finding" do
      let(:payload) do
        {
          caller: listener,
          pattern: pattern,
          subscription_group: subscription_group,
          protocol: :classic,
          findings: [
            { syntax: '\d', suggestion: "[0-9]" },
            { syntax: "+?", suggestion: "+" }
          ]
        }
      end

      let(:log_message) do
        "Pattern #{pattern_name} #{regexp.inspect} in consumer group " \
          "#{subscription_group.group.name} may be read differently by the libc of this host: " \
          '\d (use [0-9]), +? (use +)'
      end

      it "expect logger to report them all" do
        assert_includes logs[:warn], [log_message]
      end
    end
  end

  describe "#on_dead_letter_queue_dispatched" do
    let(:trigger) { listener.on_dead_letter_queue_dispatched(event) }

    let(:payload) { { caller: consumer, message: kafka_message } }
    let(:kafka_message) { create(:messages_message) }
    let(:coordinator) { create(:processing_coordinator, topic: topic) }
    let(:topic) { build(:routing_topic, name: "test") }
    let(:log_message) do
      "[#{consumer.id}] Dispatched message #{kafka_message.offset} from test-0 to DLQ topic: dlq"
    end
    let(:consumer) do
      instance = Class.new(Karafka::BaseConsumer).new
      instance.coordinator = coordinator
      topic.dead_letter_queue(topic: "dlq")
      instance
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_filtering_throttled" do
    let(:trigger) { listener.on_filtering_throttled(event) }

    let(:payload) { { caller: consumer, message: kafka_message } }
    let(:kafka_message) { create(:messages_message) }
    let(:coordinator) { create(:processing_coordinator, topic: topic) }
    let(:topic) { build(:routing_topic, name: "test") }
    let(:log_message) do
      resume_offset = kafka_message.offset
      "[#{consumer.id}] Throttled and will resume from message #{resume_offset} on test-0"
    end
    let(:consumer) do
      instance = Class.new(Karafka::BaseConsumer).new
      instance.coordinator = coordinator
      topic.dead_letter_queue(topic: "dlq")
      instance
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_filtering_expired" do
    let(:trigger) { listener.on_filtering_expired(event) }

    let(:payload) do
      {
        caller: nil,
        topic: "test",
        partition: 2,
        subscription_group: subscription_group,
        count: 3,
        first_offset: 10,
        last_offset: 14,
        ttl: 1_000
      }
    end
    let(:log_message) do
      "[#{subscription_group.id}] Expired 3 messages (offsets 10-14, ttl: 1000 ms) on test-2"
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_filtering_seek" do
    let(:trigger) { listener.on_filtering_seek(event) }

    let(:payload) { { caller: consumer, message: kafka_message } }
    let(:kafka_message) { create(:messages_message) }
    let(:coordinator) { create(:processing_coordinator, topic: topic) }
    let(:topic) { build(:routing_topic, name: "test") }
    let(:log_message) do
      seek_offset = kafka_message.offset
      "[#{consumer.id}] Post-filtering seeking to message #{seek_offset} on test-0"
    end
    let(:consumer) do
      instance = Class.new(Karafka::BaseConsumer).new
      instance.coordinator = coordinator
      topic.dead_letter_queue(topic: "dlq")
      instance
    end

    it { assert_includes logs[:info], [log_message] }
  end

  describe "#on_swarm_manager_stopping" do
    let(:trigger) { listener.on_swarm_manager_stopping(event) }

    let(:node) { build(:swarm_node) }
    let(:payload) { { node: node } }
    let(:log_message) { "Swarm manager detected unhealthy node #{node.pid}. Sending TERM signal..." }

    it "expect logger to log on error" do
      assert_includes logs[:error], [log_message]
    end
  end

  describe "#on_swarm_manager_terminating" do
    let(:trigger) { listener.on_swarm_manager_terminating(event) }

    let(:node) { build(:swarm_node) }
    let(:payload) { { node: node } }
    let(:log_message) do
      "Swarm manager detected unresponsive node #{node.pid}. Sending KILL signal..."
    end

    it "expect logger to log on error" do
      assert_includes logs[:error], [log_message]
    end
  end

  describe "#on_swarm_manager_before_fork" do
    let(:trigger) { listener.on_swarm_manager_before_fork(event) }

    let(:node) { build(:swarm_node) }
    let(:payload) { { node: node } }
    let(:log_message) { "Swarm manager starting node with id: #{node.id}" }

    it "expect logger to log on error" do
      assert_includes logs[:debug], [log_message]
    end
  end

  describe "#on_swarm_node_after_fork" do
    let(:trigger) { listener.on_swarm_node_after_fork(event) }

    let(:node) { build(:swarm_node) }
    let(:payload) { { node: node } }
    let(:log_message) { "Swarm node #{Process.pid} forked from #{Process.ppid}" }

    it "expect logger to log on error" do
      assert_includes logs[:info], [log_message]
    end
  end

  describe "#on_swarm_manager_control" do
    let(:trigger) { listener.on_swarm_manager_control(event) }

    let(:manager) { Karafka::App.config.internal.swarm.manager }
    let(:payload) { { caller: manager } }
    let(:log_message) { "Swarm manager checking nodes: #{manager.nodes.map(&:pid).join(", ")}" }

    it "expect logger to log on error" do
      assert_includes logs[:debug], [log_message]
    end
  end

  describe "#on_error_occurred" do
    let(:trigger) { listener.on_error_occurred(event) }

    let(:payload) { { caller: error_caller, error: error, type: type } }
    let(:error) { StandardError.new }
    let(:error_caller) { nil }
    let(:con_client) { Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> {}) }

    let(:con_listener) do
      subscription_group = build(:routing_subscription_group)
      Karafka::Connection::ConsumerGroups::Listener.new(
        subscription_group,
        Karafka::Processing::ConsumerGroups::JobsQueue.new,
        nil
      )
    end

    let(:consumer) do
      coordinator = create(:processing_coordinator, topic: topic, partition: 0)
      messages_metadata = build(:messages_metadata, topic: topic.name, partition: 0)
      messages = []

      messages.stubs(:metadata).returns(messages_metadata)
      messages_metadata.stubs(first_offset: 100, last_offset: 199)

      instance = Class.new(Karafka::BaseConsumer).new
      instance.coordinator = coordinator
      instance.stubs(:messages).returns(messages)

      instance
    end

    context "when it is a connection.listener.fetch_loop.error" do
      let(:log_message) { "Listener fetch loop error: #{error}" }
      let(:type) { "connection.listener.fetch_loop.error" }
      let(:error_caller) { con_listener }

      it "expects to log error with details" do
        assert_equal 2, logs[:error].size

        details = logs[:error].map(&:first).join

        assert_includes details, log_message
        assert_includes details, con_listener.subscription_group.id
        assert_includes details, con_listener.subscription_group.group.id
      end
    end

    context "when it is a consumer.initialized.error" do
      let(:type) { "consumer.initialized.error" }
      let(:log_message) { "Consumer initialized error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.consume.error" do
      let(:type) { "consumer.consume.error" }
      let(:log_message) { "Consumer consuming error: #{error}" }
      let(:error_caller) { consumer }

      it "expects to log error with details" do
        assert_equal 2, logs[:error].size

        details = logs[:error].map(&:first).join

        assert_includes details, log_message
        assert_includes details, consumer.topic.name
        assert_includes details, consumer.topic.subscription_group.id
        assert_includes details, consumer.topic.subscription_group.group.id
      end

      context "when the librdkafka error details overlap with the consumer context" do
        let(:error) do
          Rdkafka::RdkafkaError.new(-170, details: { topic: "other", partition: 99 })
        end

        it "expects to log the consumer topic and partition" do
          expected = "topic: #{consumer.topic.name}, partition: #{consumer.partition}"

          assert(logs[:error].any? { |(logged)| logged.include?(expected) })
        end

        it "expects not to log the librdkafka error topic and partition" do
          refute(logs[:error].any? { |(logged)| logged.include?("topic: other") })
          refute(logs[:error].any? { |(logged)| logged.include?("partition: 99") })
        end
      end
    end

    context "when it is a consumer.revoked.error" do
      let(:type) { "consumer.revoked.error" }
      let(:log_message) { "Consumer on revoked failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.idle.error" do
      let(:type) { "consumer.idle.error" }
      let(:log_message) { "Consumer idle failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.wrap.error" do
      let(:type) { "consumer.wrap.error" }
      let(:log_message) { "Consumer wrap failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.tick.error" do
      let(:type) { "consumer.tick.error" }
      let(:log_message) { "Consumer on tick failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.eofed.error" do
      let(:type) { "consumer.eofed.error" }
      let(:log_message) { "Consumer on eofed failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.after_consume.error" do
      let(:type) { "consumer.after_consume.error" }
      let(:log_message) { "Consumer on after_consume failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a consumer.shutdown.error" do
      let(:type) { "consumer.shutdown.error" }
      let(:log_message) { "Consumer on shutdown failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a runner.call.error" do
      let(:type) { "runner.call.error" }
      let(:log_message) { "Runner crashed due to an error: #{error}" }

      it { assert_includes logs[:fatal], [log_message] }
    end

    context "when it is a swarm.supervisor.error" do
      let(:type) { "swarm.supervisor.error" }
      let(:log_message) { "Swarm supervisor crashed due to an error: #{error}" }

      it { assert_includes logs[:fatal], [log_message] }
    end

    context "when it is an app.stopping.error" do
      let(:type) { "app.stopping.error" }

      let(:payload) do
        {
          type: type,
          error: Karafka::Errors::ForcefulShutdownError.new,
          caller: nil,
          active_listeners: [],
          alive_workers: [],
          in_processing: {}
        }
      end

      let(:log_message) do
        "Forceful Karafka server stop with: 0 active workers and 0 active listeners"
      end

      it "expect logger to log server stop" do
        assert_includes logs[:error], [log_message]
      end
    end

    context "when it is a worker.process.error" do
      let(:type) { "worker.process.error" }
      let(:log_message) { "Worker processing failed due to an error: #{error}" }

      it { assert_includes logs[:fatal], [log_message] }
    end

    context "when it is a app.forceful_stopping.error" do
      let(:type) { "app.forceful_stopping.error" }
      let(:log_message) { "Forceful shutdown error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a librdkafka.error" do
      let(:type) { "librdkafka.error" }
      let(:log_message) { "librdkafka internal error occurred: #{error}" }
      let(:error) do
        error = StandardError.new
        error.set_backtrace(%w[rdkafka/consumer.rb:1 rdkafka/consumer.rb:2 karafka/client.rb:3])
        error
      end

      it { assert_includes logs[:error], [log_message] }

      it "expect to log only the top two backtrace lines" do
        assert_includes logs[:error], ["rdkafka/consumer.rb:1\nrdkafka/consumer.rb:2"]
      end

      it "expect not to log the rest of the backtrace" do
        assert_equal 2, logs[:error].size
      end
    end

    context "when it is a connection.client.poll.error" do
      let(:type) { "connection.client.poll.error" }
      let(:log_message) { "Data polling error occurred: #{error}" }
      let(:error_caller) { con_client }

      it "expects to log error with details" do
        assert_equal 2, logs[:error].size

        details = logs[:error].map(&:first).join

        assert_includes details, log_message
        assert_includes details, con_client.subscription_group.id
        assert_includes details, con_client.subscription_group.group.id
      end

      context "when the error carries the message topic, partition and offset" do
        let(:error) do
          Rdkafka::RdkafkaError.new(
            -170,
            broker_message: "Decompression (codec 0x4) of message at 7 of 77 bytes failed",
            details: { topic: "orders", partition: 3, offset: 7 }
          )
        end

        it "expects to log them after our own context" do
          expected = "[consumer_group: #{con_client.subscription_group.group.id}, " \
            "subscription_group: #{con_client.subscription_group.id}, " \
            "topic: orders, partition: 3, offset: 7]"

          assert(logs[:error].any? { |(logged)| logged.end_with?(expected) })
        end
      end

      context "when a non-librdkafka error defines details" do
        let(:error) do
          error = StandardError.new
          error.define_singleton_method(:details) do
            { topic: "secret", partition: 9, offset: 99, token: "x" }
          end
          error
        end

        it "expects not to log any of them" do
          expected = "Data polling error occurred: #{error} " \
            "[consumer_group: #{con_client.subscription_group.group.id}, " \
            "subscription_group: #{con_client.subscription_group.id}]"

          assert_includes logs[:error], [expected]
        end
      end

      context "when the librdkafka error details have extra keys" do
        let(:error) do
          Rdkafka::RdkafkaError.new(
            -170,
            details: { topic: "orders", partition: 3, offset: 7, foo: "bar" }
          )
        end

        it "expects to log only the topic, partition and offset" do
          expected = "topic: orders, partition: 3, offset: 7"

          assert(logs[:error].any? { |(logged)| logged.include?(expected) })
        end

        it "expects not to log the extra keys" do
          refute(logs[:error].any? { |(logged)| logged.include?("foo") })
        end
      end

      context "when the librdkafka error details have placeholder values" do
        let(:error) do
          Rdkafka::RdkafkaError.new(
            -170,
            details: { topic: "orders", partition: -1, offset: -1001 }
          )
        end

        it "expects to log them as they are" do
          expected = "topic: orders, partition: -1, offset: -1001"

          assert(logs[:error].any? { |(logged)| logged.include?(expected) })
        end
      end

      context "when the librdkafka error details are empty" do
        let(:error) { Rdkafka::RdkafkaError.new(-170) }

        it "expects to log the same details as for other errors" do
          expected = "Data polling error occurred: #{error} " \
            "[consumer_group: #{con_client.subscription_group.group.id}, " \
            "subscription_group: #{con_client.subscription_group.id}]"

          assert_includes logs[:error], [expected]
        end
      end
    end

    context "when it is a callbacks.statistics.error" do
      let(:type) { "callbacks.statistics.error" }
      let(:log_message) { "callbacks.statistics processing failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a callbacks.error.error" do
      let(:type) { "callbacks.error.error" }
      let(:log_message) { "callbacks.error processing failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a connection.client.rebalance_callback.error" do
      let(:type) { "connection.client.rebalance_callback.error" }
      let(:log_message) { "Rebalance callback error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a connection.client.unsubscribe.error" do
      let(:type) { "connection.client.unsubscribe.error" }
      let(:log_message) { "Client unsubscribe error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a connection.client.commit_offsets.error" do
      let(:type) { "connection.client.commit_offsets.error" }
      let(:log_message) { "Offsets commit error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a callbacks.offset_commit.error" do
      let(:type) { "callbacks.offset_commit.error" }
      let(:log_message) { "callbacks.offset_commit processing failed due to an error: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a parallel_segments.reducer.error" do
      let(:type) { "parallel_segments.reducer.error" }
      let(:log_message) { "Parallel segments reducer error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a parallel_segments.partitioner.error" do
      let(:type) { "parallel_segments.partitioner.error" }
      let(:log_message) { "Parallel segments partitioner error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a virtual_partitions.partitioner.error" do
      let(:type) { "virtual_partitions.partitioner.error" }
      let(:log_message) { "Virtual partitions partitioner error occurred: #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when it is a different error type" do
      let(:type) { "different.error" }
      let(:log_message) { "different.error error occurred: #{error.class} - #{error}" }

      it { assert_includes logs[:error], [log_message] }
    end

    context "when caller provides no error details" do
      let(:type) { "consumer.consume.error" }
      let(:error_caller) { Object.new }

      before do
        listener.stubs(:error_details).with(event).returns(nil)
      end

      it "does not include error details in the message" do
        expected_message = "Consumer consuming error: #{error}"
        assert_includes logs[:error], [expected_message]
      end
    end
  end

  describe "#on_rebalance_partitions_revoked" do
    let(:trigger) { listener.on_rebalance_partitions_revoked(event) }

    let(:group_id) { "group1" }
    let(:group_prefix) { "Group #{group_id} rebalance" }

    context "when no partitions are revoked" do
      let(:payload) do
        {
          tpl: {},
          group_id: group_id,
          consumer_group_id: group_id,
          client_id: client_id
        }
      end

      let(:log_message) { "[#{client_id}] #{group_prefix}: No partitions revoked" }

      it "expect logger to log that no partitions were revoked" do
        assert_includes logs[:info], [log_message]
      end
    end

    context "when partitions are revoked" do
      let(:payload) do
        {
          tpl: {
            "topic1" => [stub(partition: 0), stub(partition: 1)],
            "topic2" => [stub(partition: 0)]
          },
          group_id: group_id,
          consumer_group_id: group_id,
          client_id: client_id
        }
      end

      it "expect logger to log revoked partitions for each topic" do
        assert_includes logs[:info], ["[#{client_id}] #{group_prefix}: topic1-[0,1] revoked"]
        assert_includes logs[:info], ["[#{client_id}] #{group_prefix}: topic2-[0] revoked"]
      end
    end
  end

  describe "#on_rebalance_partitions_assigned" do
    let(:trigger) { listener.on_rebalance_partitions_assigned(event) }

    let(:group_id) { "group1" }
    let(:group_prefix) { "Group #{group_id} rebalance" }

    context "when no partitions are assigned" do
      let(:payload) do
        {
          tpl: {},
          group_id: group_id,
          consumer_group_id: group_id,
          client_id: client_id
        }
      end

      let(:log_message) { "[#{client_id}] #{group_prefix}: No partitions assigned" }

      it "expect logger to log that no partitions were assigned" do
        assert_includes logs[:info], [log_message]
      end
    end

    context "when partitions are assigned" do
      let(:payload) do
        {
          tpl: {
            "topic1" => [stub(partition: 0), stub(partition: 1)],
            "topic2" => [stub(partition: 0)]
          },
          group_id: group_id,
          consumer_group_id: group_id,
          client_id: client_id
        }
      end

      it "expect logger to log assigned partitions for each topic" do
        assert_includes logs[:info], ["[#{client_id}] #{group_prefix}: topic1-[0,1] assigned"]

        assert_includes logs[:info], ["[#{client_id}] #{group_prefix}: topic2-[0] assigned"]
      end
    end
  end

  describe "error types coverage" do
    let(:trigger) { nil }

    it "handles all error types defined in the source code" do
      coverage = ErrorTypesChecker.check_logging_listener_coverage(described_class)

      assert_empty coverage[:missing],
        "Logger listener is missing handlers for: #{coverage[:missing].join(", ")}"
    end
  end
end
