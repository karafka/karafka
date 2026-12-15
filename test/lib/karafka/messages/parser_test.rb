# frozen_string_literal: true

describe_current do
  let(:parser) { described_class.new }

  # Minitest reserves `message`
  let(:consumed_message) { build(:messages_message) }

  it "expect to call the message deserializer and return the deserialized payload" do
    assert_equal({}, parser.call(consumed_message))
  end
end
