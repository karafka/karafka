# frozen_string_literal: true

describe_current do
  let(:routing_topic) { build(:routing_topic) }
  let(:fetched_message) { build(:kafka_fetched_message, key: rand.to_s) }
  let(:received_at) { Time.now }

  describe "#call" do
    let(:result) { described_class.call(fetched_message, routing_topic, received_at) }

    it { assert_kind_of Karafka::Messages::Message, result }
    it { assert_equal fetched_message.payload, result.raw_payload }
    it { assert_equal fetched_message.payload.to_f, result.payload }
    it { assert_equal fetched_message.partition, result.metadata.partition }
    it { assert_equal fetched_message.partition, result.partition }
    it { assert_equal fetched_message.offset, result.metadata.offset }
    it { assert_equal fetched_message.offset, result.offset }
    it { assert_equal fetched_message.key, result.metadata.key }
    it { assert_equal fetched_message.key, result.key }
    it { assert_equal fetched_message.timestamp, result.metadata.timestamp }
    it { assert_equal fetched_message.timestamp, result.timestamp }
    it { assert_equal received_at, result.received_at }
    it { assert_equal routing_topic.name, result.metadata.topic }
    it { assert_equal routing_topic.deserializers, result.metadata.deserializers }
    it { assert_equal fetched_message.key, result.metadata.raw_key }
    it { assert_equal fetched_message.headers, result.metadata.raw_headers }
    it { assert_same result, result.metadata.message }

    context "when message does not have headers" do
      it { assert_equal({}, result.metadata.headers) }
      it { assert_equal({}, result.headers) }
    end

    context "when message does have headers" do
      let(:headers) { { rand => rand } }
      let(:fetched_message) { build(:kafka_fetched_message, headers: headers) }

      it { assert_equal headers, result.metadata.headers }
      it { assert_equal headers, result.headers }
    end
  end
end
