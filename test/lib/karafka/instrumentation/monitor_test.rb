# frozen_string_literal: true

describe_current do
  let(:monitor) { described_class.new }

  describe "#instrument" do
    let(:result) { rand }
    let(:event_name) { "error.occurred" }
    let(:consumer) { stub(topic: rand.to_s).responds_like_instance_of(Karafka::BaseConsumer) }
    let(:instrumentation) do
      monitor.instrument(
        event_name,
        caller: self,
        consumer: consumer,
        error: StandardError
      ) { result }
    end

    it "expect to return blocks execution value" do
      assert_equal result, instrumentation
    end
  end

  describe "#subscribe" do
    context "when we have a block based listener" do
      let(:subscription) { Karafka.monitor.subscribe(event_name) { nil } }
      let(:exception) { Karafka::Core::Monitoring::Notifications::EventNotRegistered }

      context "when we try to subscribe to an unsupported event" do
        let(:event_name) { "unsupported" }

        it { assert_raises(exception) { subscription } }
      end

      context "when we try to subscribe to a supported event" do
        let(:event_name) { "error.occurred" }

        it { subscription }
      end
    end

    context "when we have an object listener" do
      let(:subscription) { Karafka.monitor.subscribe(listener.new) }
      let(:listener) do
        Class.new do
          def on_error_occurred(_event)
            true
          end
        end
      end

      it { subscription }
    end
  end
end
