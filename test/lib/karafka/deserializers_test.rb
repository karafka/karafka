# frozen_string_literal: true

describe_current do
  it "is a backwards compatible alias for Karafka::Deserializing::Deserializers" do
    assert_same Karafka::Deserializing::Deserializers, described_class
  end

  it "exposes the default deserializers under the pre-2.6.2 namespace" do
    assert_same Karafka::Deserializing::Deserializers::Payload, described_class::Payload
    assert_same Karafka::Deserializing::Deserializers::Key, described_class::Key
    assert_same Karafka::Deserializing::Deserializers::Headers, described_class::Headers
  end
end
