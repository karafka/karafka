# frozen_string_literal: true

describe_current do
  let(:topic) { Karafka::Routing::ShareGroups::Topic.new(:events, group) }

  let(:group) { Karafka::Routing::ShareGroups::Group.new("webhooks") }

  let(:default_payload_deserializer) { Karafka::Deserializing::Deserializers::Payload }
  let(:default_key_deserializer) { Karafka::Deserializing::Deserializers::Key }
  let(:default_headers_deserializer) { Karafka::Deserializing::Deserializers::Headers }

  describe "#deserializing" do
    context "when using default deserializers" do
      it "sets default payload deserializer" do
        assert_kind_of default_payload_deserializer, topic.deserializing.payload
      end

      it "sets default key deserializer" do
        assert_kind_of default_key_deserializer, topic.deserializing.key
      end

      it "sets default headers deserializer" do
        assert_kind_of default_headers_deserializer, topic.deserializing.headers
      end
    end

    context "when custom deserializers are specified" do
      let(:custom_payload_deserializer) { rand }
      let(:custom_key_deserializer) { rand }
      let(:custom_headers_deserializer) { rand }

      before do
        topic.deserializing(
          payload: custom_payload_deserializer,
          key: custom_key_deserializer,
          headers: custom_headers_deserializer
        )
      end

      it "overrides default payload deserializer" do
        assert_equal custom_payload_deserializer, topic.deserializing.payload
      end

      it "overrides default key deserializer" do
        assert_equal custom_key_deserializer, topic.deserializing.key
      end

      it "overrides default headers deserializer" do
        assert_equal custom_headers_deserializer, topic.deserializing.headers
      end
    end
  end

  describe "#deserializers" do
    it "is an alias for #deserializing" do
      assert_equal topic.deserializing, topic.deserializers
    end
  end

  describe "#deserializers?" do
    it "is an alias for #deserializing?" do
      assert_same true, topic.deserializers?
    end
  end

  describe "#deserializing?" do
    it "returns true" do
      assert_same true, topic.deserializing?
    end
  end

  describe "#to_h" do
    it "includes deserializers in the topic hash" do
      assert_equal topic.deserializing.to_h, topic.to_h[:deserializers]
    end
  end
end
