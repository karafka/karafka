# frozen_string_literal: true

RSpec.describe_current do
  subject(:consumer) do
    consumer = described_class.new
    consumer.client = client
    consumer.coordinator = coordinator
    consumer.singleton_class.include Karafka::Processing::ConsumerGroups::Strategies::Default
    consumer
  end

  let(:client) { instance_double(Karafka::Connection::ConsumerGroups::Client, pause: true) }
  let(:messages) { [message1, message2] }
  let(:coordinator) { build(:processing_coordinator, seek_offset: 0) }
  let(:message1) { build(:messages_message, raw_payload: payload1.to_json) }
  let(:message2) { build(:messages_message, raw_payload: payload2.to_json) }
  let(:payload1) { { "1" => "2" } }
  let(:payload2) { { "3" => "4" } }

  before do
    allow(Karafka::App).to receive(:stopping?).and_return(false)
    allow(client).to receive(:assignment_lost?).and_return(false)
  end

  context "when messages are available to the consumer" do
    before do
      consumer.messages = messages

      allow(coordinator).to receive(:revoked?).and_return(false)

      allow(client).to receive(:mark_as_consumed).with(messages.first)
      allow(client).to receive(:mark_as_consumed).with(messages.last)

      allow(ActiveJob::Base).to receive(:execute).with(payload1)
      allow(ActiveJob::Base).to receive(:execute).with(payload2)
    end

    it "expect to decode them and run active job executor" do
      consumer.consume

      expect(ActiveJob::Base).to have_received(:execute).with(payload1)
      expect(ActiveJob::Base).to have_received(:execute).with(payload2)
    end

    it "expect to mark as consumed on each message" do
      consumer.consume

      expect(client).to have_received(:mark_as_consumed).with(messages.first)
      expect(client).to have_received(:mark_as_consumed).with(messages.last)
    end
  end

  context "when a job is being executed" do
    let(:executed_job_id_key) { described_class::EXECUTED_JOB_ID_KEY }
    let(:messages) { [message1] }
    let(:payload1) { { "job_id" => "job-1" } }

    before do
      consumer.messages = messages

      allow(coordinator).to receive(:revoked?).and_return(false)
      allow(client).to receive(:mark_as_consumed)
    end

    it "expect to expose the job id only while the job runs" do
      executed_job_id = nil

      allow(ActiveJob::Base).to receive(:execute) do
        executed_job_id = Thread.current[executed_job_id_key]
      end

      consumer.consume

      expect(executed_job_id).to eq("job-1")
      expect(Thread.current[executed_job_id_key]).to be_nil
    end

    it "expect to clear the job id when the job fails" do
      allow(ActiveJob::Base).to receive(:execute).and_raise(StandardError)

      expect { consumer.consume }.to raise_error(StandardError)
      expect(Thread.current[executed_job_id_key]).to be_nil
    end

    context "when an outer job is being executed" do
      before { Thread.current[executed_job_id_key] = "outer-job" }

      after { Thread.current[executed_job_id_key] = nil }

      it "expect to restore the outer job id after the job" do
        allow(ActiveJob::Base).to receive(:execute)

        consumer.consume

        expect(Thread.current[executed_job_id_key]).to eq("outer-job")
      end

      it "expect to restore the outer job id when the job fails" do
        allow(ActiveJob::Base).to receive(:execute).and_raise(StandardError)

        expect { consumer.consume }.to raise_error(StandardError)
        expect(Thread.current[executed_job_id_key]).to eq("outer-job")
      end
    end
  end
end
