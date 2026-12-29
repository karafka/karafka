# frozen_string_literal: true

describe_current do
  let(:info_cli) { described_class.new }

  it { assert_operator described_class, :<, Karafka::Cli::Base }

  describe "#call" do
    let(:logged) { [] }

    before do
      lines = logged
      Karafka.logger.stubs(:info).with { |line| lines << line }
    end

    context "when running info on lgpl" do
      let(:info) do
        [
          "Karafka version: #{Karafka::VERSION}",
          "Ruby version: #{RUBY_DESCRIPTION}",
          "Rdkafka version: #{Rdkafka::VERSION}",
          "Consumer groups count: #{Karafka::App.routes.consumer_groups.size}",
          "Share groups count: #{Karafka::App.routes.share_groups.size}",
          "Subscription groups count: #{Karafka::App.subscription_groups.values.flatten.size}",
          "Workers count: #{Karafka::App.config.concurrency}",
          "Instance client id: #{Karafka::App.config.client_id}",
          "Boot file: #{Karafka.boot_file}",
          "Environment: #{Karafka.env}",
          "License: LGPL-3.0"
        ].join("\n")
      end

      before do
        Karafka::App.config.license.token = false
      end

      it "expect to print details of this Karafka app instance" do
        info_cli.call
        assert_includes logged, described_class::BANNER
        assert_includes logged, info
      end
    end

    context "when running info on pro" do
      let(:info) do
        [
          "Karafka version: #{Karafka::VERSION} + Pro",
          "Ruby version: #{RUBY_DESCRIPTION}",
          "Rdkafka version: #{Rdkafka::VERSION}",
          "Consumer groups count: #{Karafka::App.routes.consumer_groups.size}",
          "Share groups count: #{Karafka::App.routes.share_groups.size}",
          "Subscription groups count: #{Karafka::App.subscription_groups.values.flatten.size}",
          "Workers count: #{Karafka::App.config.concurrency}",
          "Instance client id: #{Karafka::App.config.client_id}",
          "Boot file: #{Karafka.boot_file}",
          "Environment: #{Karafka.env}",
          "License: Commercial",
          "License entity: #{Karafka::App.config.license.entity}"
        ].join("\n")
      end

      before do
        Karafka::App.config.license.token = true
        Karafka::App.config.license.entity = rand.to_s
      end

      after do
        Karafka::App.config.license.token = false
        Karafka::App.config.license.entity = ""
      end

      it "expect to print details of this Karafka app instance" do
        info_cli.call
        assert_includes logged, described_class::BANNER
        assert_includes logged, info
      end
    end

    context "when running without --extended" do
      before do
        Karafka::App.config.license.token = false
      end

      it "expect not to print routing info" do
        info_cli.call
        assert_empty logged.grep(/Routing/)
      end

      it "expect not to print config section" do
        info_cli.call
        assert_empty logged.grep(/========== Config/)
      end

      it "expect not to print kafka config section" do
        info_cli.call
        assert_empty logged.grep(/Kafka Config/)
      end
    end

    context "when running with --extended and a single consumer group" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          consumer_group :test_group do
            topic :test_topic do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it "expect to print routing section with consumer group" do
        info_cli.call
        refute_empty logged.grep(/Routing/)
        refute_empty logged.grep(/Consumer group: test_group/)
      end

      it "expect to print topic details" do
        info_cli.call
        refute_empty logged.grep(/Topic: test_topic/)
      end

      it "expect to print topic attributes" do
        info_cli.call
        refute_empty logged.grep(/max_messages:/)
        refute_empty logged.grep(/max_wait_time:/)
        refute_empty logged.grep(/initial_offset:/)
      end

      it "expect to print subscription group info" do
        info_cli.call
        refute_empty logged.grep(/Subscription group:/)
        refute_empty logged.grep(/kafka\[group\.id\]:/)
      end

      it "expect to print config section" do
        info_cli.call
        refute_empty logged.grep(/========== Config =/)
        refute_empty logged.grep(/client_id:/)
        refute_empty logged.grep(/concurrency:/)
        refute_empty logged.grep(/shutdown_timeout:/)
      end

      it "expect to print kafka config section" do
        info_cli.call
        refute_empty logged.grep(/Kafka Config =/)
      end

      context "when kafka config contains sensitive keys" do
        before do
          Karafka::App.config.stubs(:kafka).returns(
            "bootstrap.servers": "localhost:9092",
            "sasl.password": "s3cr3t",
            "ssl.key.password": "keypass",
            "sasl.oauthbearer.client.secret": "oauth_secret",
            "ssl.key.pem": "private_key_pem",
            "sasl.oauthbearer.assertion.private.key.pem": "assertion_key_pem",
            "sasl.oauthbearer.assertion.private.key.passphrase": "assertion_key_pass",
            ssl_key: "ssl_key_value",
            "ssl.certificate.pem": "certificate_pem",
            "security.protocol": "sasl_ssl"
          )
        end

        it "expect to redact sensitive values" do
          info_cli.call
          refute_empty logged.grep(/sasl\.password: \[REDACTED\]/)
          refute_empty logged.grep(/ssl\.key\.password: \[REDACTED\]/)
          refute_empty logged.grep(/sasl\.oauthbearer\.client\.secret: \[REDACTED\]/)
          refute_empty logged.grep(/ssl\.key\.pem: \[REDACTED\]/)
          refute_empty logged.grep(/sasl\.oauthbearer\.assertion\.private\.key\.pem: \[REDACTED\]/)
          refute_empty logged.grep(/sasl\.oauthbearer\.assertion\.private\.key\.passphrase: \[REDACTED\]/)
          refute_empty logged.grep(/ssl_key: \[REDACTED\]/)
        end

        it "expect not to leak the redacted values" do
          info_cli.call
          assert_empty logged.grep(/assertion_key_pem|assertion_key_pass|ssl_key_value/)
        end

        it "expect not to redact non-sensitive values" do
          info_cli.call
          refute_empty logged.grep(/bootstrap\.servers: localhost:9092/)
          refute_empty logged.grep(/security\.protocol: sasl_ssl/)
          refute_empty logged.grep(/ssl\.certificate\.pem: certificate_pem/)
        end
      end
    end

    context "when running with --extended and multiple consumer groups" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          consumer_group :group_one do
            topic :topic_a do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end

          consumer_group :group_two do
            topic :topic_b do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it "expect to print both consumer groups" do
        info_cli.call
        refute_empty logged.grep(/Consumer group: group_one/)
        refute_empty logged.grep(/Consumer group: group_two/)
      end

      it "expect to print both topics" do
        info_cli.call
        refute_empty logged.grep(/Topic: topic_a/)
        refute_empty logged.grep(/Topic: topic_b/)
      end
    end

    context "when running with --extended and topic has explicit kafka overrides" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :overridden_topic do
            consumer Class.new(Karafka::BaseConsumer)
            kafka(inherit: true, "auto.offset.reset": "latest")
          end
        end
      end

      it "expect to print kafka overrides" do
        info_cli.call
        refute_empty logged.grep(/kafka overrides:/)
      end
    end

    context "when running with --extended and topic kafka overrides contain sensitive keys" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :secret_topic do
            consumer Class.new(Karafka::BaseConsumer)
            kafka(inherit: true, "sasl.password": "topsecret")
          end
        end
      end

      it "expect to redact sensitive values in the overrides" do
        info_cli.call
        refute_empty logged.grep(/kafka overrides:.*\[REDACTED\]/)
      end

      it "expect not to leak the sensitive value" do
        info_cli.call
        assert_empty logged.grep(/topsecret/)
      end
    end

    context "when running with --extended and topic has no explicit kafka overrides" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :plain_topic do
            consumer Class.new(Karafka::BaseConsumer)
          end
        end
      end

      it "expect not to print kafka overrides" do
        info_cli.call
        assert_empty logged.grep(/kafka overrides:/)
      end
    end

    context "when running with --extended and topic has dead_letter_queue" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :dlq_topic do
            consumer Class.new(Karafka::BaseConsumer)
            dead_letter_queue(topic: "dlq_target", max_retries: 3)
          end
        end
      end

      it "expect to print dead_letter_queue feature" do
        info_cli.call
        refute_empty logged.grep(/Features:/)
        refute_empty logged.grep(/dead_letter_queue:/)
      end
    end

    context "when running with --extended and consumer group active status" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          consumer_group :active_group do
            topic :some_topic do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it "expect to print consumer group with active status" do
        info_cli.call
        refute_empty logged.grep(/Consumer group: active_group \(active\)/)
      end
    end

    context "when running with --extended and subscription group position" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          consumer_group :pos_group do
            topic :pos_topic do
              consumer Class.new(Karafka::BaseConsumer)
            end
          end
        end
      end

      it "expect to print subscription group with position" do
        info_cli.call
        refute_empty logged.grep(/\[position: \d+\]/)
      end
    end

    context "when running with --extended and topic with consumer_persistence" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :persistence_topic do
            consumer Class.new(Karafka::BaseConsumer)
          end
        end
      end

      it "expect to print consumer_persistence in topic details" do
        info_cli.call
        refute_empty logged.grep(/consumer_persistence:/)
      end

      it "expect to print pause settings in topic details" do
        info_cli.call
        refute_empty logged.grep(/pause_timeout:/)
        refute_empty logged.grep(/pause_max_timeout:/)
        refute_empty logged.grep(/pause_with_exponential_backoff:/)
      end
    end

    context "when running with --extended and a share group" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          share_group :share_test_group do
            topic :share_test_topic do
              consumer Class.new(Karafka::ShareConsumer)
            end
          end
        end
      end

      it "expect to print the share topic details" do
        info_cli.call
        refute_empty logged.grep(/Share group: share_test_group/)
        refute_empty logged.grep(/^ {6}consumer_persistence:/)
      end

      it "expect not to print the settings share topics do not use" do
        info_cli.call
        assert_empty logged.grep(/^ {6}initial_offset:/)
        assert_empty logged.grep(/^ {6}pause_timeout:/)
      end
    end

    context "when running with --extended and config settings" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)

        Karafka::App.consumer_groups.draw do
          topic :any_topic do
            consumer Class.new(Karafka::BaseConsumer)
          end
        end
      end

      it "expect to print strict config values" do
        info_cli.call
        refute_empty logged.grep(/strict_topics_namespacing:/)
        refute_empty logged.grep(/strict_declarative_topics:/)
      end

      it "expect to print group_id" do
        info_cli.call
        refute_empty logged.grep(/group_id:/)
      end
    end

    context "when running with --extended and empty routing" do
      before do
        Karafka::App.config.license.token = false
        info_cli.stubs(:options).returns(extended: true)
      end

      it "expect to print routing section header even with no groups" do
        info_cli.call
        refute_empty logged.grep(/Routing/)
      end

      it "expect to still print config section" do
        info_cli.call
        refute_empty logged.grep(/========== Config =/)
      end

      it "expect to still print kafka config section" do
        info_cli.call
        refute_empty logged.grep(/Kafka Config =/)
      end
    end
  end

  describe "#names" do
    it { assert_equal %w[info], info_cli.class.names }
  end
end
