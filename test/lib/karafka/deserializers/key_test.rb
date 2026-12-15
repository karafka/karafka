# frozen_string_literal: true

describe_current do
  let(:deserializer) { described_class.new }

  # Minitest reserves `metadata`
  let(:message_metadata) { Karafka::Messages::Metadata.new(raw_key: "test_key") }

  describe "#call" do
    it "returns the raw_key from the metadata" do
      assert_equal "test_key", deserializer.call(message_metadata)
    end
  end
end
