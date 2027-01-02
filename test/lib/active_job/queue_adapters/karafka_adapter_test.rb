# frozen_string_literal: true

describe_current do
  let(:adapter) { ActiveJob::QueueAdapters::KarafkaAdapter.new }

  let(:job) { ActiveJob::Base.new }
  let(:dispatcher) { Karafka::App.config.internal.active_job.dispatcher }

  describe "#enqueue_at" do
    it "expect to indicate, that it is not supported" do
      assert_raises(Karafka::Errors::ProFeatureRequiredError) { adapter.enqueue_at(job, 5.minutes.from_now) }
    end
  end

  describe "#enqueue" do
    it "expect to delegate to a proper dispatcher based on the configuration" do
      dispatcher.expects(:dispatch).with(job)
      adapter.enqueue(job)
    end
  end

  describe "#enqueue_all" do
    let(:jobs) { [ActiveJob::Base.new, ActiveJob::Base.new] }

    before do
      dispatcher.stubs(:dispatch_many).with(jobs)
    end

    it "expect to delegate to a proper dispatcher based on the configuration" do
      dispatcher.expects(:dispatch_many).with(jobs)
      adapter.enqueue_all(jobs)
    end

    it "expect to return total count of enqueued jobs" do
      assert_equal jobs.size, adapter.enqueue_all(jobs)
    end
  end

  describe ".enqueue_after_transaction_commit?" do
    it { assert_same true, adapter.enqueue_after_transaction_commit? }
  end

  describe "#stopping?" do
    it "expect to accept the job, which Rails 8.2 passes" do
      Karafka::App.stubs(:done?).returns(true)

      assert_same true, adapter.stopping?(job)
    end
  end
end
