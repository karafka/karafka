# frozen_string_literal: true

describe_current do
  let(:consumer) do
    instance = Karafka::BaseConsumer.new
    instance.coordinator = coordinator
    instance.producer = producer
    instance.singleton_class.include(described_class)
    instance
  end

  let(:coordinator) { build(:processing_coordinator) }
  let(:producer) { stub(produce_async: true).responds_like_instance_of(WaterDrop::Producer) }
  # Minitest reserves `message`
  let(:dead_letter_queue_message) { build(:messages_message, raw_payload: "broken") }
  let(:expected_dispatch) { { topic: "dlq-topic", payload: "broken" } }

  before { coordinator.topic.dead_letter_queue(topic: "dlq-topic") }

  it { assert_equal %i[dead_letter_queue], described_class::FEATURES }

  describe "#dispatch_to_dead_letter_queue" do
    it "expect to dispatch the raw payload to the DLQ topic" do
      producer.expects(:produce_async).with(expected_dispatch)

      consumer.dispatch_to_dead_letter_queue(dead_letter_queue_message)
    end
  end

  describe "#dispatch_to_dlq" do
    it "expect to keep dispatching to the DLQ topic under the older name" do
      producer.expects(:produce_async).with(expected_dispatch)

      consumer.dispatch_to_dlq(dead_letter_queue_message)
    end
  end
end
