# frozen_string_literal: true

describe_current do
  let(:deserializer) { described_class.new }

  # Minitest reserves `metadata`
  let(:message_metadata) { Karafka::Messages::Metadata.new(raw_headers: "test_headers") }

  describe "#call" do
    it "returns the raw_headers from the metadata" do
      assert_equal "test_headers", deserializer.call(message_metadata)
    end
  end
end
