# frozen_string_literal: true

describe_current do
  let(:messages) do
    Karafka::Messages::Builders::Messages.call(messages_array, topic, 0, received_at)
  end

  let(:deserialized_payload) { { rand.to_s => rand.to_s } }
  let(:serialized_payload) { deserialized_payload.to_json }
  let(:topic) { build(:routing_topic) }
  let(:message1) { build(:messages_message, raw_payload: serialized_payload) }
  let(:message2) { build(:messages_message, raw_payload: serialized_payload) }
  let(:messages_array) { [message1, message2] }
  let(:received_at) { Time.now }

  describe "#to_a" do
    it "expect not to deserialize data and return raw messages" do
      assert_same false, messages.to_a.first.deserialized?
    end

    it "expect to return copy of the underlying array" do
      ar1 = messages.to_a
      ar2 = messages.to_a

      refute_same ar2, ar1
    end
  end

  describe "#raw" do
    it "expect to return the underlying messages array directly" do
      assert_equal messages_array, messages.raw
    end

    it "expect to return the same array instance each time" do
      ar1 = messages.raw
      ar2 = messages.raw

      assert_same ar2, ar1
    end

    it "expect not to deserialize messages" do
      assert_same false, messages.raw.first.deserialized?
    end

    it "expect to bypass any patched each method" do
      # Track #each calls via a prepended module on a subclass to avoid polluting the main class
      each_calls = []

      tracking_module = Module.new do
        define_method(:each) do |&block|
          each_calls << true
          super(&block)
        end
      end

      # Create a subclass with the tracking module to avoid affecting other tests
      patched_messages_class = Class.new(Karafka::Messages::Messages) do
        prepend tracking_module
      end

      # Create an instance of the patched class
      patched_messages = patched_messages_class.new(messages_array, topic.deserializers)

      # Using raw.each should NOT trigger the patched each
      each_calls.clear
      patched_messages.raw.each(&:itself)
      assert_empty each_calls

      # Using regular each SHOULD trigger the patched each
      each_calls.clear
      patched_messages.each(&:itself)
      refute_empty each_calls
    end
  end

  describe "#deserialize!" do
    it "expect to deserialize all the messages and return deserialized" do
      messages.deserialize!
      messages.to_a.each { |params| assert_same true, params.deserialized? }
    end
  end

  describe "#each" do
    it "expect not to deserialize each at a time" do
      messages.each_with_index do |params, index|
        assert_same false, params.deserialized?
        next if index > 0

        assert_same false, messages.to_a[index + 1].deserialized?
      end
    end
  end

  describe "#payloads" do
    it "expect to return deserialized payloads from messages within a batch" do
      assert_equal [deserialized_payload, deserialized_payload], messages.payloads
    end

    context "when payloads were used for the first time" do
      before { messages.payloads }

      it "expect to mark as serialized all the messages inside the batch" do
        assert_same true, messages.to_a.all?(&:deserialized?)
      end
    end
  end

  describe "#raw_payloads" do
    it "expect to return raw payloads from messages within a batch" do
      assert_equal [serialized_payload, serialized_payload], messages.raw_payloads
    end

    context "when payloads were used for the first time" do
      before { messages.payloads }

      it "expect to still keep the raw references" do
        assert_equal [serialized_payload, serialized_payload], messages.raw_payloads
      end
    end
  end

  describe "#first" do
    it "expect to return first element without deserializing" do
      assert_equal messages.to_a[0], messages.first
      assert_same false, messages.first.deserialized?
    end
  end

  describe "#last" do
    it "expect to return last element without deserializing" do
      assert_equal messages.to_a[-1], messages.last
      assert_same false, messages.last.deserialized?
    end
  end

  describe "#size" do
    it { assert_equal messages.to_a.size, messages.size }
  end

  describe "#empty?" do
    it { assert_same false, messages.empty? }
  end
end
