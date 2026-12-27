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

    context "when only the payload deserializer is specified" do
      let(:custom_payload_deserializer) { rand }

      before { topic.deserializers(payload: custom_payload_deserializer) }

      it { assert_equal custom_payload_deserializer, topic.deserializers.payload }
      it { assert_kind_of default_key_deserializer, topic.deserializers.key }
      it { assert_kind_of default_headers_deserializer, topic.deserializers.headers }
    end

    context "when nil deserializers are specified" do
      before { topic.deserializers(payload: nil, key: nil, headers: nil) }

      it { assert_nil topic.deserializers.payload }
      it { assert_nil topic.deserializers.key }
      it { assert_nil topic.deserializers.headers }
    end

    context "when deserializers were already set up" do
      let(:custom_payload_deserializer) { rand }

      before { topic.deserializers }

      it "keeps the first configuration" do
        first = topic.deserializers

        assert_same first, topic.deserializers(payload: custom_payload_deserializer)
      end

      it "does not allocate on repeated calls" do
        skip("GC.stat has no total_allocated_objects on this Ruby") unless
          GC.stat.key?(:total_allocated_objects)

        topic.deserializers
        before = GC.stat(:total_allocated_objects)
        100.times { topic.deserializers }

        # Defaults built on each call would allocate 3 objects per call
        assert_operator GC.stat(:total_allocated_objects) - before, :<, 10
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
