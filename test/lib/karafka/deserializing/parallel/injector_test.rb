# frozen_string_literal: true

describe_current do
  describe ".call" do
    # Payloads that each of the messages received
    let(:injected) { Array.new(3) { [] } }
    let(:messages) do
      injected.map do |payloads|
        stub(deserialized?: false)
          .responds_like_instance_of(Karafka::Messages::Message)
          .tap { |msg| msg.stubs(:payload=).with { |payload| payloads << payload } }
      end
    end

    context "when results is nil" do
      it "does nothing" do
        described_class.call(messages, nil)

        assert_equal [[], [], []], injected
      end
    end

    context "when results are present" do
      let(:results) { %w[payload1 payload2 payload3] }

      it "injects payloads into messages" do
        described_class.call(messages, results)

        assert_equal ["payload1"], injected[0]
        assert_equal ["payload2"], injected[1]
        assert_equal ["payload3"], injected[2]
      end
    end

    context "when a message was already deserialized inline" do
      let(:results) { %w[payload1 payload2 payload3] }

      before { messages[1].stubs(:deserialized?).returns(true) }

      it "does not replace its payload" do
        described_class.call(messages, results)

        assert_empty injected[1]
      end

      it "still injects into the other messages" do
        described_class.call(messages, results)

        assert_equal ["payload1"], injected[0]
        assert_equal ["payload3"], injected[2]
      end
    end

    context "when results contain deserialization errors" do
      let(:error_marker) { Karafka::Deserializing::Parallel::DESERIALIZATION_ERROR }
      let(:results) { [error_marker, "payload2", "payload3"] }

      it "skips messages with errors, leaving them for lazy deserialization retry" do
        described_class.call(messages, results)

        assert_empty injected[0]
      end

      it "still injects successful results" do
        described_class.call(messages, results)

        assert_equal ["payload2"], injected[1]
        assert_equal ["payload3"], injected[2]
      end
    end

    context "when multiple errors are present" do
      let(:error_marker) { Karafka::Deserializing::Parallel::DESERIALIZATION_ERROR }
      let(:results) { [error_marker, error_marker, "payload3"] }

      it "skips all error messages" do
        described_class.call(messages, results)

        assert_empty injected[0]
        assert_empty injected[1]
        assert_equal ["payload3"], injected[2]
      end
    end
  end
end
