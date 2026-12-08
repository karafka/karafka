# frozen_string_literal: true

describe_current do
  let(:base_params_class) { described_class }
  let(:headers) { { message_type: "test" } }
  let(:raw_key) { rand.to_s }

  describe "instance methods" do
    # Minitest reserves `message` and `metadata`
    let(:consumed_message) { base_params_class.new(raw_payload, message_metadata) }

    let(:deserializer) { ->(_) { 1 } }
    let(:message_metadata) do
      Karafka::Messages::Metadata.new.tap do |metadata|
        metadata["raw_key"] = raw_key
        metadata["deserializers"] = Karafka::Routing::Features::ConsumerGroups::Deserializers::Config.new(
          payload: deserializer
        )
      end
    end

    describe "#deserialize!" do
      let(:raw_payload) { rand }

      context "when message payload is already deserialized" do
        before do
          consumed_message.payload
        end

        it "expect not to deserialize again and return self" do
          consumed_message.expects(:deserialize).never

          assert_equal 1, consumed_message.payload
        end
      end

      context "when message payload was not yet deserializeds" do
        let(:raw_payload) { stub }
        let(:deserialized_payload) { { stub => stub } }

        before do
          consumed_message
            .stubs(:deserialize)
            .returns(deserialized_payload)
        end

        it "expect to merge with deserialized data that is under payload key" do
          assert_equal deserialized_payload, consumed_message.payload
        end

        it "expect to mark as deserialized" do
          consumed_message.payload
          assert_same true, consumed_message.deserialized?
        end
      end

      context "when deserialization error occurs" do
        let(:payload) { stub }
        let(:deserialized_payload) { { stub => stub } }

        before do
          consumed_message
            .stubs(:deserialize)
            .raises(Karafka::Errors::BaseError)

          begin
            consumed_message.payload
          rescue Karafka::Errors::BaseError
            false
          end
        end

        it "expect not to mark raw payload as deserialized" do
          assert_same false, consumed_message.deserialized?
        end
      end
    end

    describe "#deserialize" do
      let(:deserializer) { stub }
      let(:raw_payload) { stub }

      context "when we are able to successfully deserialize" do
        let(:deserialized_payload) { { rand => rand } }

        before do
          deserializer
            .stubs(:call)
            .with(consumed_message)
            .returns(deserialized_payload)
        end

        it "expect to return payload in a message key" do
          assert_equal deserialized_payload, consumed_message.send(:deserialize)
        end
      end
    end

    describe "#tombstone?" do
      context "when the raw_key is present and raw_payload is nil" do
        let(:raw_key) { "some_key" }
        let(:raw_payload) { nil }

        it "returns true" do
          assert_same true, consumed_message.tombstone?
        end
      end

      context "when the raw_key is present and raw_payload is not nil" do
        let(:raw_key) { "some_key" }
        let(:raw_payload) { "some_payload" }

        it "returns false" do
          assert_same false, consumed_message.tombstone?
        end
      end

      context "when the raw_key is nil and raw_payload is nil" do
        let(:raw_key) { nil }
        let(:raw_payload) { nil }

        it "returns false" do
          assert_same false, consumed_message.tombstone?
        end
      end

      context "when the raw_key is nil and raw_payload is not nil" do
        let(:raw_key) { nil }
        let(:raw_payload) { "some_payload" }

        it "returns false" do
          assert_same false, consumed_message.tombstone?
        end
      end
    end
  end
end
