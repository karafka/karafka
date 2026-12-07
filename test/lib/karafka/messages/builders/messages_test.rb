# frozen_string_literal: true

describe_current do
  let(:message1) { build(:kafka_fetched_message) }
  let(:message2) { build(:kafka_fetched_message) }
  let(:kafka_messages) { [message1, message2] }
  let(:routing_topic) { build(:routing_topic) }
  let(:partition) { rand(10) }
  let(:received_at) { Time.new }

  describe "#call" do
    let(:result) do
      described_class.call(kafka_messages, routing_topic, partition, received_at)
    end

    it { assert_kind_of Karafka::Messages::Messages, result }
  end
end
