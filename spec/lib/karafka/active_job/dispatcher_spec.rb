# frozen_string_literal: true

RSpec.describe_current do
  subject(:dispatcher) { described_class.new }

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

  before { allow(Time).to receive(:now).and_return(time_now) }

  describe "#dispatch" do
    context "when we dispatch without any changes to the defaults" do
      before { allow(Karafka.producer).to receive(:produce_async) }

      it "expect to use proper encoder and async producer to dispatch the job" do
        dispatcher.dispatch(job)

        expect(Karafka.producer).to have_received(:produce_async).with(
          topic: job.queue_name,
          payload: serialized_payload
        )
      end
    end

    context "when we want to dispatch sync" do
      before do
        job_class.karafka_options(dispatch_method: :produce_sync)
        allow(Karafka.producer).to receive(:produce_sync)
      end

      it "expect to use proper encoder and sync producer to dispatch the job" do
        dispatcher.dispatch(job)

        expect(Karafka.producer).to have_received(:produce_sync).with(
          topic: job.queue_name,
          payload: serialized_payload
        )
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
      before { allow(Karafka.producer).to receive(:produce_many_async) }

      it "expect to use proper encoder and async producer to dispatch the jobs" do
        dispatcher.dispatch_many(jobs)

        expect(Karafka.producer).to have_received(:produce_many_async).with(jobs_messages)
      end
    end

    context "when we want to dispatch sync" do
      before do
        job_class.karafka_options(dispatch_many_method: :produce_many_sync)
        allow(Karafka.producer).to receive(:produce_many_sync)
      end

      it "expect to use proper encoder and sync producer to dispatch the jobs" do
        dispatcher.dispatch_many(jobs)

        expect(Karafka.producer).to have_received(:produce_many_sync).with(jobs_messages)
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

      before do
        allow(Karafka.producer).to receive(:produce_many_async)
        allow(Karafka.producer).to receive(:produce_many_sync)
      end

      it "expect to dispatch them with correct dispatching methods" do
        dispatcher.dispatch_many(jobs)

        expect(Karafka.producer).to have_received(:produce_many_async).with([jobs_messages[0]])
        expect(Karafka.producer).to have_received(:produce_many_sync).with([jobs_messages[1]])
      end
    end
  end

  describe "#dispatch_at" do
    let(:job_error) { StandardError.new("job failed") }
    let(:executed_job_id_key) { Karafka::ActiveJob::Consumer::EXECUTED_JOB_ID_KEY }

    before { allow(Karafka.monitor).to receive(:instrument).and_call_original }

    after { Thread.current[executed_job_id_key] = nil }

    it "expect to raise an error as future is not supported in the OSS version" do
      expect { dispatcher.dispatch_at(job, time_now + 10) }.to raise_error(NotImplementedError)
    end

    it "expect the future dispatch error to name Karafka Pro" do
      expect { dispatcher.dispatch_at(job, time_now + 10) }
        .to raise_error(NotImplementedError, /requires Karafka Pro/)
    end

    it "expect not to raise an error on current time dispatches" do
      allow(Karafka.producer).to receive(:produce_async)

      expect { dispatcher.dispatch_at(job, time_now) }.not_to raise_error
    end

    context "when a consumer executes this job and it is retried in the future" do
      before { Thread.current[executed_job_id_key] = job.job_id }

      it "expect to re-raise the job error" do
        expect { retry_in_rescue(job) }.to raise_error(job_error)
      end

      it "expect to report it once per job class" do
        retried_jobs = Array.new(3) { job_class.new }

        retried_jobs.each do |retried_job|
          Thread.current[executed_job_id_key] = retried_job.job_id
          expect { retry_in_rescue(retried_job) }.to raise_error(job_error)
        end

        expect(Karafka.monitor).to have_received(:instrument).with(
          "active_job.delayed_retry.unsupported",
          hash_including(caller: dispatcher, job: retried_jobs.first, error: job_error)
        ).once
        expect(Karafka.monitor)
          .to have_received(:instrument).with("active_job.delayed_retry.unsupported", anything).once
      end

      it "expect to report each job class" do
        job2 = job_class2.new
        Thread.current[executed_job_id_key] = job.job_id
        expect { retry_in_rescue(job) }.to raise_error(job_error)
        Thread.current[executed_job_id_key] = job2.job_id
        expect { retry_in_rescue(job2) }.to raise_error(job_error)

        expect(Karafka.monitor).to have_received(:instrument).with(
          "active_job.delayed_retry.unsupported", hash_including(job: job)
        ).once
        expect(Karafka.monitor).to have_received(:instrument).with(
          "active_job.delayed_retry.unsupported", hash_including(job: job2)
        ).once
      end

      it "expect not to dispatch the job" do
        allow(Karafka.producer).to receive(:produce_async)

        expect { retry_in_rescue(job) }.to raise_error(job_error)
        expect(Karafka.producer).not_to have_received(:produce_async)
      end
    end

    context "when a consumer executes this job and it is scheduled with no error" do
      before { Thread.current[executed_job_id_key] = job.job_id }

      it "expect to raise NotImplementedError" do
        expect { dispatcher.dispatch_at(job, time_now + 10) }.to raise_error(NotImplementedError)
      end
    end

    context "when a consumer executes another job that schedules this one in its rescue" do
      before { Thread.current[executed_job_id_key] = job_class.new.job_id }

      it "expect to raise NotImplementedError and not to report a delayed retry" do
        expect { retry_in_rescue(job) }.to raise_error(NotImplementedError)
        expect(Karafka.monitor)
          .not_to have_received(:instrument).with("active_job.delayed_retry.unsupported", anything)
      end
    end

    context "when a consumer executes a continuable job and it is resumed in the future" do
      let(:continuable_job_class) do
        Class.new(ActiveJob::Base) do
          extend Karafka::ActiveJob::JobExtensions
          include ActiveJob::Continuable
        end
      end

      let(:continuable_job) { continuable_job_class.new }
      let(:interrupt) { ActiveJob::Continuation::Interrupt.new("Interrupted (stopping)") }

      before { Thread.current[executed_job_id_key] = continuable_job.job_id }

      it "expect to raise NotImplementedError with the resume options hint on an interrupt" do
        expect { retry_in_rescue(continuable_job, interrupt) }
          .to raise_error(NotImplementedError, /resume_options = \{ wait: 0 \}/)
        expect(Karafka.monitor)
          .not_to have_received(:instrument).with("active_job.delayed_retry.unsupported", anything)
      end

      it "expect to raise NotImplementedError on an error after the job advanced" do
        allow(continuable_job.continuation).to receive(:advanced?).and_return(true)

        expect { retry_in_rescue(continuable_job) }.to raise_error(NotImplementedError)
        expect(Karafka.monitor)
          .not_to have_received(:instrument).with("active_job.delayed_retry.unsupported", anything)
      end

      it "expect to re-raise the job error on an error before the job advanced" do
        expect { retry_in_rescue(continuable_job) }.to raise_error(job_error)
      end

      context "when errors after advancing do not resume the job" do
        before do
          continuable_job_class.resume_errors_after_advancing = false
          allow(continuable_job.continuation).to receive(:advanced?).and_return(true)
        end

        it "expect to re-raise the job error" do
          expect { retry_in_rescue(continuable_job) }.to raise_error(job_error)
        end
      end
    end

    context "when no consumer executes a job and it is scheduled in a rescue" do
      it "expect to raise NotImplementedError" do
        expect { retry_in_rescue(job) }.to raise_error(NotImplementedError)
      end
    end
  end

  # Schedules the job in the future while its error is being handled, as Rails `#retry_on` does
  #
  # @param retried_job [ActiveJob::Base]
  # @param error [Exception] error being handled
  def retry_in_rescue(retried_job, error = job_error)
    raise error
  rescue error.class
    dispatcher.dispatch_at(retried_job, time_now + 3)
  end
end
