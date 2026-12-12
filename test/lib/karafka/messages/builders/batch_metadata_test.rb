# frozen_string_literal: true

describe_current do
  let(:routing_topic) { build(:routing_topic) }
  let(:message1) { build(:kafka_fetched_message, timestamp: 5.seconds.ago) }
  let(:message2) { build(:kafka_fetched_message, timestamp: 3.seconds.ago) }
  let(:kafka_batch) { [message1, message2] }
  let(:scheduled_at) { Time.now - 1.second }
  let(:partition) { rand(10) }

  describe "#call" do
    let(:result) { described_class.call(kafka_batch, routing_topic, partition, scheduled_at) }

    let(:now) { Time.now }

    before do
      # Built before the stub, so it holds the real current time
      current_time = now
      Time.stubs(:now).returns(current_time)
    end

    it { assert_kind_of Karafka::Messages::BatchMetadata, result }
    it { assert_equal kafka_batch.size, result.size }
    it { assert_equal partition, result.partition }
    it { assert_equal kafka_batch.first.offset, result.first_offset }
    it { assert_equal kafka_batch.last.offset, result.last_offset }
    it { assert_equal routing_topic.name, result.topic }
    it { assert_equal routing_topic.deserializers, result.deserializers }
    it { assert_nil result.deserialization }
    it { assert_equal scheduled_at, result.scheduled_at }

    it "expect to have processed_at set to nil, since not yet picked up" do
      assert_nil result.processed_at
    end

    context "when processed_at is assigned to the build metadata" do
      before { result.processed_at = Time.now }

      it { assert_includes 3000..3100, result.consumption_lag }
      it { assert_includes 1000..1100, result.processing_lag }
    end

    context "when there are no messages in the messages array" do
      let(:kafka_batch) { [] }

      it { assert_kind_of Karafka::Messages::BatchMetadata, result }
      it { assert_equal 0, result.size }
      it { assert_equal partition, result.partition }
      it { assert_equal(-1001, result.first_offset) }
      it { assert_equal(-1001, result.last_offset) }
      it { assert_equal routing_topic.name, result.topic }
      it { assert_equal routing_topic.deserializers, result.deserializers }
      it { assert_equal scheduled_at, result.scheduled_at }
    end

    context "when building with messages from the future (time drift)" do
      before { message2.stubs(:timestamp).returns(now + 100) }

      it "expect to use current machine now as the batch should not come from the future" do
        assert_equal now, result.created_at
      end
    end
  end
end
