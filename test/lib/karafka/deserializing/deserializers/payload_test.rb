# frozen_string_literal: true

describe_current do
  let(:deserializer) { described_class.new }

  let(:params) do
    metadata = Karafka::Messages::Metadata.new
    metadata["deserializers"] = Karafka::Routing::Features::ConsumerGroups::Deserializing::Config.new(
      payload: deserializer
    )

    Karafka::Messages::Message.new(
      raw_payload,
      metadata
    )
  end

  describe "#initialize" do
    it "inherits from Base" do
      assert_equal Karafka::Deserializing::Deserializers::Base, described_class.superclass
    end

    it "is frozen for Ractor shareability" do
      assert_predicate deserializer, :frozen?
    end
  end

  describe "#call" do
    context "when deserializing valid JSON raw_payload" do
      let(:content_source) { { rand.to_s => rand.to_s } }
      let(:raw_payload) { content_source.to_json }

      it "expect to deserialize" do
        assert_equal content_source, params.payload
      end
    end

    context "when raw_payload is malformatted" do
      let(:raw_payload) { "abc" }
      let(:expected_error) { JSON::ParserError }

      it "expect to raise with Karafka internal deserializing error" do
        assert_raises(expected_error) { params.payload }
      end
    end

    context "when we deserialize nil that can be used for log compaction" do
      let(:raw_payload) { nil }

      it "expect to deserialize" do
        assert_nil params.payload
      end
    end
  end
end
