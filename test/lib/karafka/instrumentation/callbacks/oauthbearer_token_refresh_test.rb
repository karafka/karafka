# frozen_string_literal: true

describe_current do
  let(:bearer) { stub(name: "TestBearer").responds_like_instance_of(Rdkafka::Consumer) }
  let(:rd_config) { stub.responds_like_instance_of(Rdkafka::Config) }
  let(:token_refresh) { described_class.new(bearer) }
  let(:monitor) { Karafka::Instrumentation::Monitor.new }
  let(:previous_monitor) { Karafka::App.config.monitor }
  let(:instrumented) { [] }
  let(:instrument_stubbed) { true }

  before do
    previous_monitor
    monitor.stubs(:instrument).with { |*args| instrumented << args } if instrument_stubbed
    Karafka::App.config.monitor = monitor
    bearer.stubs(:closed?).returns(false)
  end

  after { Karafka::App.config.monitor = previous_monitor }

  describe "#call" do
    context "when the bearer name matches" do
      it "calls Karafka.monitor.instrument with correct parameters" do
        token_refresh.call(rd_config, "TestBearer")

        assert_includes(
          instrumented,
          [
            "oauthbearer.token_refresh",
            {
              bearer: bearer,
              caller: token_refresh
            }
          ]
        )
      end
    end

    context "when the bearer name does not match" do
      it "does not call Karafka.monitor.instrument" do
        token_refresh.call(rd_config, "AnotherBearer")

        assert_empty instrumented
      end
    end

    context "when oauth bearer handler contains error" do
      let(:statistics) { { "name" => client_name } }
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end

        bearer.stubs(:oauthbearer_set_token_failure)
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.oauthbearer_token_refresh.error", tracked_errors.first[:type]
      end
    end

    context "when the listener raises" do
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "token endpoint down"
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end

        bearer.expects(:oauthbearer_set_token_failure).with("StandardError")
      end

      it "reports the error class to librdkafka so it asks for a new token again" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.oauthbearer_token_refresh.error", tracked_errors.first[:type]
      end
    end

    context "when the listener raises an error whose message contains a NUL byte" do
      # Keeps the real instrumentation, so the subscriber below is called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "body \x00 with binary"
        end

        bearer.expects(:oauthbearer_set_token_failure).with("StandardError")
      end

      it "reports the class, because librdkafka refuses strings with a NUL byte" do
        token_refresh.call(rd_config, "TestBearer")
      end
    end

    context "when the listener raises an anonymous error with an empty message" do
      let(:anonymous_error) { Class.new(StandardError) }

      # Keeps the real instrumentation, so the subscriber below is called
      let(:instrument_stubbed) { false }

      before do
        error = anonymous_error

        monitor.subscribe("oauthbearer.token_refresh") do
          raise error.new("")
        end

        bearer.expects(:oauthbearer_set_token_failure).with(anonymous_error.to_s)
      end

      it "reports a non-empty reason, because librdkafka refuses an empty one" do
        token_refresh.call(rd_config, "TestBearer")
      end
    end

    context "when the listener raises an error whose message raises" do
      let(:broken_message_error) do
        Class.new(StandardError) do
          def message
            raise "message unavailable"
          end
        end
      end

      # Keeps the real instrumentation, so the subscriber below is called
      let(:instrument_stubbed) { false }

      before do
        error = broken_message_error

        monitor.subscribe("oauthbearer.token_refresh") do
          raise error.new
        end

        bearer.expects(:oauthbearer_set_token_failure).with(broken_message_error.to_s)
      end

      it "reports the class without touching the message" do
        token_refresh.call(rd_config, "TestBearer")
      end
    end

    context "when the listener reports the failure itself and then raises" do
      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          bearer.oauthbearer_set_token_failure("endpoint down")
          raise StandardError, "boom"
        end

        bearer.expects(:oauthbearer_set_token_failure).with("endpoint down")
        bearer.expects(:oauthbearer_set_token_failure).with("StandardError")
      end

      it "reports the raised error as a second failure too" do
        token_refresh.call(rd_config, "TestBearer")
      end
    end

    context "when reporting the failure to librdkafka raises" do
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "token endpoint down"
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end

        bearer.stubs(:oauthbearer_set_token_failure).raises(RuntimeError, "failure report refused")
      end

      it "publishes both errors and does not let either escape the callback" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 2, tracked_errors.size
        assert_equal "callbacks.oauthbearer_token_refresh.error", tracked_errors.first[:type]
        assert_equal "callbacks.oauthbearer_set_token_failure.error", tracked_errors.last[:type]
        assert_instance_of RuntimeError, tracked_errors.last[:error]
      end
    end

    context "when the bearer is closing" do
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscriber below is called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "token endpoint down"
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
        end

        bearer.stubs(:closed?).returns(true)
        bearer.expects(:oauthbearer_set_token_failure).never
      end

      it "publishes the refresh error but does not report, because close would hang on it" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.oauthbearer_token_refresh.error", tracked_errors.first[:type]
      end
    end

    context "when a subscriber raises on the failure-report error" do
      let(:tracked_errors) { [] }
      let(:logged_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "token endpoint down"
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
          raise "subscriber down" if event[:type] == "callbacks.oauthbearer_set_token_failure.error"
        end

        Karafka.logger.stubs(:error).with { |*args| logged_errors << args }

        bearer.stubs(:oauthbearer_set_token_failure).raises(RuntimeError, "failure report refused")
      end

      it "keeps the subscriber error inside the callback" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 2, tracked_errors.size
      end

      it "logs both errors, because the logger is the last resort" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 1, logged_errors.size
        assert_match(/RuntimeError: subscriber down/, logged_errors.first.join)
        assert_match(/RuntimeError: failure report refused/, logged_errors.first.join)
      end
    end

    context "when the logger raises on the last-resort report" do
      let(:tracked_errors) { [] }

      # Keeps the real instrumentation, so the subscribers below are called
      let(:instrument_stubbed) { false }

      before do
        monitor.subscribe("oauthbearer.token_refresh") do
          raise StandardError, "token endpoint down"
        end

        local_errors = tracked_errors

        monitor.subscribe("error.occurred") do |event|
          local_errors << event
          raise "subscriber down" if event[:type] == "callbacks.oauthbearer_set_token_failure.error"
        end

        Karafka.logger.stubs(:error).raises(RuntimeError, "logger down")

        bearer.stubs(:oauthbearer_set_token_failure).raises(RuntimeError, "failure report refused")
      end

      it "keeps the logger error inside the callback" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 2, tracked_errors.size
      end
    end
  end
end
