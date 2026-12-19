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
      end

      it "expect to contain in, notify and continue as we do not want to crash rdkafka" do
        token_refresh.call(rd_config, "TestBearer")

        assert_equal 1, tracked_errors.size
        assert_equal "callbacks.oauthbearer_token_refresh.error", tracked_errors.first[:type]
      end
    end
  end
end
