# frozen_string_literal: true

describe_current do
  let(:topic) do
    build(:routing_topic).tap do |topic|
      topic.singleton_class.prepend described_class
    end
  end

  let(:default_payload_deserializer) { Karafka::Deserializers::Payload }
  let(:default_key_deserializer) { Karafka::Deserializers::Key }
  let(:default_headers_deserializer) { Karafka::Deserializers::Headers }

  describe "#deserializers" do
    context "when using default deserializers" do
      it "sets default payload deserializer" do
        assert_kind_of default_payload_deserializer, topic.deserializers.payload
      end

      it "sets default key deserializer" do
        assert_kind_of default_key_deserializer, topic.deserializers.key
      end

      it "sets default headers deserializer" do
        assert_kind_of default_headers_deserializer, topic.deserializers.headers
      end
    end

    context "when custom deserializers are specified" do
      let(:custom_payload_deserializer) { rand }
      let(:custom_key_deserializer) { rand }
      let(:custom_headers_deserializer) { rand }

      before do
        topic.deserializers(
          payload: custom_payload_deserializer,
          key: custom_key_deserializer,
          headers: custom_headers_deserializer
        )
      end

      it "overrides default payload deserializer" do
        assert_equal custom_payload_deserializer, topic.deserializers.payload
      end

      it "overrides default key deserializer" do
        assert_equal custom_key_deserializer, topic.deserializers.key
      end

      it "overrides default headers deserializer" do
        assert_equal custom_headers_deserializer, topic.deserializers.headers
      end
    end
  end

  describe "#deserializers?" do
    it "returns true" do
      assert_same true, topic.deserializers?
    end
  end

  describe "#to_h" do
    it "includes deserializers in the topic hash" do
      assert_equal topic.deserializers.to_h, topic.to_h[:deserializers]
    end
  end
end
