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
    it "expect to raise an error as future is not supported in the OSS version" do
      expect { dispatcher.dispatch_at(job, time_now + 10) }.to raise_error(NotImplementedError)
    end

    it "expect not to raise an error on current time dispatches" do
      allow(Karafka.producer).to receive(:produce_async)

      expect { dispatcher.dispatch_at(job, time_now) }.not_to raise_error
    end
  end

  describe "unrouted queues warning" do
    let(:warning_config) { Karafka::App.config.internal.active_job.unrouted_queues_warning }
    let(:original_active) { warning_config.active }
    let(:event_name) { "active_job.queue.unrouted" }

    before do
      original_active
      allow(Karafka.monitor).to receive(:instrument).and_call_original
      allow(Karafka.producer).to receive(:produce_async)
      allow(Karafka.producer).to receive(:produce_many_async)
      allow(Karafka.producer).to receive(:produce_many_sync)
    end

    after { warning_config.active = original_active }

    context "when the job queue has no active_job_topic route" do
      before { Karafka::App.routes.draw { active_job_topic :other } }

      it "expect to notify once per queue on repeated dispatches" do
        2.times { dispatcher.dispatch(job) }

        expect(Karafka.monitor).to have_received(:instrument).with(
          event_name,
          caller: dispatcher,
          job: job,
          queue_name: "default"
        ).once
      end

      it "expect to notify on dispatch_many" do
        dispatcher.dispatch_many([job_class.new, job_class.new])

        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
          .once
      end

      it "expect to notify on dispatch_at with current time" do
        dispatcher.dispatch_at(job, time_now)

        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
      end

      it "expect to notify for each unrouted queue" do
        dispatcher.dispatch_many([job_class.new, job_class2.new])

        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "test2"))
      end

      it "expect to still dispatch the job" do
        dispatcher.dispatch(job)

        expect(Karafka.producer).to have_received(:produce_async)
      end
    end

    context "when the job queue has an active_job_topic route" do
      before { Karafka::App.routes.draw { active_job_topic :default } }

      it "expect not to notify" do
        dispatcher.dispatch(job)

        expect(Karafka.monitor).not_to have_received(:instrument).with(event_name, anything)
      end
    end

    context "when the app routes no active_job_topic" do
      before do
        Karafka::App.routes.draw do
          topic :regular do
            consumer Class.new(Karafka::BaseConsumer)
          end
        end
      end

      it "expect not to notify" do
        dispatcher.dispatch(job)

        expect(Karafka.monitor).not_to have_received(:instrument).with(event_name, anything)
      end
    end

    context "when routes are drawn after the first dispatch" do
      it "expect to notify only once routes exist" do
        dispatcher.dispatch(job)

        expect(Karafka.monitor).not_to have_received(:instrument).with(event_name, anything)

        Karafka::App.routes.draw { active_job_topic :other }
        dispatcher.dispatch(job)

        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
          .once
      end
    end

    context "when many threads dispatch to the same unrouted queue at the same time" do
      let(:threads_count) { 5 }
      let(:start) { Queue.new }

      before do
        Karafka::App.routes.draw { active_job_topic :other }

        # Slow routes reads keep all threads past the first check before any marks the queue
        allow(Karafka::App).to receive(:routes).and_wrap_original do |original|
          sleep(0.1)
          original.call
        end
      end

      it "expect to notify once" do
        threads = Array.new(threads_count) do
          Thread.new do
            start.pop
            dispatcher.dispatch(job)
          end
        end

        threads_count.times { start << true }
        threads.each(&:join)

        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
          .once
      end
    end

    context "when a dispatcher subclass defines initialize without calling super" do
      subject(:dispatcher) do
        Class.new(described_class) do
          def initialize
            @custom = true
          end
        end.new
      end

      before { Karafka::App.routes.draw { active_job_topic :other } }

      it "expect to dispatch and notify" do
        dispatcher.dispatch(job)

        expect(Karafka.producer).to have_received(:produce_async)
        expect(Karafka.monitor)
          .to have_received(:instrument)
          .with(event_name, hash_including(queue_name: "default"))
      end
    end

    context "when the warning is turned off" do
      before do
        warning_config.active = false
        Karafka::App.routes.draw { active_job_topic :other }
      end

      it "expect not to notify" do
        dispatcher.dispatch(job)

        expect(Karafka.monitor).not_to have_received(:instrument).with(event_name, anything)
      end
    end
  end
end
