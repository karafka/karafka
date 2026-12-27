# frozen_string_literal: true

describe_current do
  let(:topic) { build(:routing_topic) }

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

      it "freezes the default payload deserializer so Ractor workers can share it" do
        assert_predicate topic.deserializing.payload, :frozen?
      end

      it "does not freeze the default key deserializer" do
        refute_predicate topic.deserializing.key, :frozen?
      end

      it "does not freeze the default headers deserializer" do
        refute_predicate topic.deserializing.headers, :frozen?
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

    context "when only the payload deserializer is specified" do
      let(:custom_payload_deserializer) { rand }

      before { topic.deserializing(payload: custom_payload_deserializer) }

      it { assert_equal custom_payload_deserializer, topic.deserializing.payload }
      it { assert_kind_of default_key_deserializer, topic.deserializing.key }
      it { assert_kind_of default_headers_deserializer, topic.deserializing.headers }
    end

    context "when nil deserializers are specified" do
      before { topic.deserializing(payload: nil, key: nil, headers: nil) }

      it { assert_nil topic.deserializing.payload }
      it { assert_nil topic.deserializing.key }
      it { assert_nil topic.deserializing.headers }
    end

    context "when deserializing was already set up" do
      let(:custom_payload_deserializer) { rand }

      before { topic.deserializing }

      it "keeps the first configuration" do
        first = topic.deserializing

        assert_same first, topic.deserializing(payload: custom_payload_deserializer)
      end

      it "does not allocate on repeated calls" do
        skip("GC.stat has no total_allocated_objects on this Ruby") unless
          GC.stat.key?(:total_allocated_objects)

        topic.deserializing
        before = GC.stat(:total_allocated_objects)
        100.times { topic.deserializing }

        # Defaults built on each call would allocate 3 objects per call
        assert_operator GC.stat(:total_allocated_objects) - before, :<, 10
      end
    end
  end

  describe "#deserializers (backwards compatible alias)" do
    it "works as alias for deserializing" do
      assert_equal topic.deserializing, topic.deserializers
    end

    it "can be used to configure deserializers" do
      custom = rand
      topic.deserializers(payload: custom)
      assert_equal custom, topic.deserializing.payload
    end
  end

  describe "#deserializing?" do
    it "returns true" do
      assert_same true, topic.deserializing?
    end
  end

  describe "#deserializers? (backwards compatible alias)" do
    it "works as alias for deserializing?" do
      assert_equal topic.deserializing?, topic.deserializers?
    end
  end

  describe "#to_h" do
    it "includes deserializers in the topic hash" do
      assert_equal topic.deserializing.to_h, topic.to_h[:deserializers]
    end
  end
end
