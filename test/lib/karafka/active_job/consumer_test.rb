# frozen_string_literal: true

describe_current do
  let(:consumer) do
    consumer = described_class.new
    consumer.client = client
    consumer.coordinator = coordinator
    consumer.singleton_class.include Karafka::Processing::ConsumerGroups::Strategies::Default
    consumer
  end

  let(:client) do
    stub(pause: true).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
  end

  let(:messages) { [message1, message2] }
  let(:coordinator) { build(:processing_coordinator, seek_offset: 0) }
  let(:message1) { build(:messages_message, raw_payload: payload1.to_json) }
  let(:message2) { build(:messages_message, raw_payload: payload2.to_json) }
  let(:payload1) { { "1" => "2" } }
  let(:payload2) { { "3" => "4" } }

  before do
    Karafka::App.stubs(:stopping?).returns(false)
    client.stubs(:assignment_lost?).returns(false)
  end

  context "when messages are available to the consumer" do
    before do
      consumer.messages = messages

      coordinator.stubs(:revoked?).returns(false)

      client.stubs(:mark_as_consumed).with(messages.first)
      client.stubs(:mark_as_consumed).with(messages.last)

      ActiveJob::Base.stubs(:execute).with(payload1)
      ActiveJob::Base.stubs(:execute).with(payload2)
    end

    it "expect to decode them and run active job executor" do
      ActiveJob::Base.expects(:execute).with(payload1)
      ActiveJob::Base.expects(:execute).with(payload2)

      consumer.consume
    end

    it "expect to mark as consumed on each message" do
      client.expects(:mark_as_consumed).with(messages.first)
      client.expects(:mark_as_consumed).with(messages.last)

      consumer.consume
    end
  end
end
