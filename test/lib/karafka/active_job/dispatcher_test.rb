# frozen_string_literal: true

describe_current do
  let(:dispatcher) { described_class.new }

  let(:job_class) do
    Class.new(ActiveJob::Base) do
      extend Karafka::ActiveJob::JobExtensions
    end
  end

  let(:job_class2) do
    Class.new(ActiveJob::Base) do
      extend Karafka::ActiveJob::JobExtensions

      queue_as :test2

      karafka_options(dispatch_many_method: :produce_many_sync)
    end
  end

  let(:job) { job_class.new }
  let(:serialized_payload) { ActiveSupport::JSON.encode(job.serialize) }
  let(:time_now) { Time.now }

  before do
    # `Time.now` is stubbed here, so the lazy `let` has to be read first
    current_time = time_now
    Time.stubs(:now).returns(current_time)
  end

  describe "#dispatch" do
    context "when we dispatch without any changes to the defaults" do
      it "expect to use proper encoder and async producer to dispatch the job" do
        Karafka.producer.expects(:produce_async).with(
          topic: job.queue_name,
          payload: serialized_payload
        )

        dispatcher.dispatch(job)
      end
    end

    context "when we want to dispatch sync" do
      before { job_class.karafka_options(dispatch_method: :produce_sync) }

      it "expect to use proper encoder and sync producer to dispatch the job" do
        Karafka.producer.expects(:produce_sync).with(
          topic: job.queue_name,
          payload: serialized_payload
        )

        dispatcher.dispatch(job)
      end
    end
  end

  describe "#dispatch_many" do
    let(:jobs) { [job_class.new, job_class.new] }
    let(:jobs_messages) do
      [
        {
          topic: jobs[0].queue_name,
          payload: ActiveSupport::JSON.encode(jobs[0].serialize)
        },
        {
          topic: jobs[1].queue_name,
          payload: ActiveSupport::JSON.encode(jobs[1].serialize)
        }
      ]
    end

    context "when we dispatch without any changes to the defaults" do
      it "expect to use proper encoder and async producer to dispatch the jobs" do
        Karafka.producer.expects(:produce_many_async).with(jobs_messages)

        dispatcher.dispatch_many(jobs)
      end
    end

    context "when we want to dispatch sync" do
      before { job_class.karafka_options(dispatch_many_method: :produce_many_sync) }

      it "expect to use proper encoder and sync producer to dispatch the jobs" do
        Karafka.producer.expects(:produce_many_sync).with(jobs_messages)

        dispatcher.dispatch_many(jobs)
      end
    end

    context "when jobs have different dispatch many methods" do
      let(:jobs) { [job_class.new, job_class2.new] }
      let(:jobs_messages) do
        [
          {
            topic: jobs[0].queue_name,
            payload: ActiveSupport::JSON.encode(jobs[0].serialize)
          },
          {
            topic: jobs[1].queue_name,
            payload: ActiveSupport::JSON.encode(jobs[1].serialize)
          }
        ]
      end

      it "expect to dispatch them with correct dispatching methods" do
        Karafka.producer.expects(:produce_many_async).with([jobs_messages[0]])
        Karafka.producer.expects(:produce_many_sync).with([jobs_messages[1]])

        dispatcher.dispatch_many(jobs)
      end
    end

    context "when a job in the batch is scheduled for the future" do
      let(:scheduled_job) { job_class.new }
      let(:jobs) { [job_class.new, scheduled_job] }

      before { scheduled_job.scheduled_at = time_now + 10 }

      it "expect to refuse the batch before dispatching any of its jobs" do
        Karafka.producer.expects(:produce_many_async).never

        error = assert_raises(Karafka::Errors::ProFeatureRequiredError) { dispatcher.dispatch_many(jobs) }

        assert_match(/requires Karafka Pro/, error.message)
      end
    end

    context "when a job in the batch is scheduled in the past" do
      let(:scheduled_job) { job_class.new }
      let(:jobs) { [job_class.new, scheduled_job] }

      before { scheduled_job.scheduled_at = time_now - 10 }

      it "expect to dispatch it as an ordinary job" do
        Karafka.producer.expects(:produce_many_async).with(jobs_messages)

        dispatcher.dispatch_many(jobs)
      end
    end

    context "when the batch is empty" do
      let(:jobs) { [] }

      it "expect not to dispatch anything" do
        Karafka.producer.expects(:produce_many_async).never

        dispatcher.dispatch_many(jobs)
      end
    end
  end

  describe "#dispatch_at" do
    it "expect to raise an error as future is not supported in the OSS version" do
      assert_raises(Karafka::Errors::ProFeatureRequiredError) { dispatcher.dispatch_at(job, time_now + 10) }
    end

    it "expect the future dispatch error to name Karafka Pro" do
      error = assert_raises(Karafka::Errors::ProFeatureRequiredError) { dispatcher.dispatch_at(job, time_now + 10) }
      assert_match(/requires Karafka Pro/, error.message)
    end

    it "expect not to name any error when none is being handled" do
      error = assert_raises(Karafka::Errors::ProFeatureRequiredError) { dispatcher.dispatch_at(job, time_now + 10) }
      refute_includes error.message, "after:"
    end

    it "expect not to raise an error on current time dispatches" do
      Karafka.producer.expects(:produce_async)

      dispatcher.dispatch_at(job, time_now)
    end

    context "when scheduled in the future while an error is being handled" do
      let(:job_error) { StandardError.new("job failed") }

      let(:schedule_in_rescue) do
        lambda do
          raise job_error
        rescue
          dispatcher.dispatch_at(job, time_now + 3)
        end
      end

      it "expect to raise ProFeatureRequiredError naming the handled error" do
        error = assert_raises(Karafka::Errors::ProFeatureRequiredError) { schedule_in_rescue.call }
        assert_match(/after: StandardError: job failed/, error.message)
      end

      it "expect to keep the handled error as the cause" do
        error = assert_raises(Karafka::Errors::ProFeatureRequiredError) { schedule_in_rescue.call }
        assert_equal job_error, error.cause
      end
    end
  end
end
