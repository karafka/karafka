# frozen_string_literal: true

describe_current do
  let(:worker) do
    described_class.new(queue, pool).tap do |worker|
      worker.async_call("spec.worker")
    end
  end

  let(:queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:deregistered) { [] }
  let(:pool) do
    pool = stub(size: 5).responds_like_instance_of(Karafka::Processing::WorkersPool)
    pool.stubs(:deregister).with { |*args| deregistered << args }
    pool
  end
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  # Since this worker has a background thread, we need to initialize the worker before running
  # any specs
  before do
    queue.pool = pool
    calls
    worker
  end

  # Thread#kill returns before the killed thread runs its ensure block, which instruments
  # "worker.completed". Without the join, that event can land in a later spec that mocks the
  # monitor.
  after do
    worker.terminate
    worker.join
  end

  describe "#join" do
    before { queue.close }

    it { worker.join }
  end

  describe "#terminate" do
    it "expect to kill the underlying thread" do
      assert_same true, worker.alive?

      worker.terminate
      worker.join

      assert_same false, worker.alive?
    end
  end

  describe "#process" do
    before do
      queue.stubs(:complete).with { |*args| calls[:complete] << args }
      queue.stubs(:tick).with { |*args| calls[:tick] << args }
    end

    context "when the job is a queue closing operation" do
      before { queue.close }

      it { assert_empty calls[:complete] }
    end

    context "when it is a non-closing, blocking job" do
      let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true, wrap: true) }

      before do
        job.stubs(:wrap).yields
        job.stubs(:before_call).with { |*args| calls[:before_call] << args }
        job.stubs(:call).with { |*args| calls[:call] << args }
        job.stubs(:after_call).with { |*args| calls[:after_call] << args }

        queue << job
        # Force the background job work, so we can validate the expectation as the thread will
        # execute correctly the given job
        Thread.pass
        sleep(0.05)
      end

      it { assert_empty calls[:tick] }
      it { assert_equal [[]], calls[:before_call] }
      it { assert_equal [[]], calls[:call] }
      it { assert_equal [[]], calls[:after_call] }
      it { assert_equal [[job]], calls[:complete] }
    end

    context "when it is a non-closing, non-blocking job" do
      let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true, non_blocking?: true) }

      before do
        job.stubs(:wrap).yields
        job.stubs(:before_call).with { |*args| calls[:before_call] << args }
        job.stubs(:call).with { |*args| calls[:call] << args }
        job.stubs(:after_call).with { |*args| calls[:after_call] << args }

        queue << job
        # Force the background job work, so we can validate the expectation as the thread will
        # execute correctly the given job
        Thread.pass
        sleep(0.05)
      end

      it { assert_equal [[job.group_id]], calls[:tick] }
      it { assert_equal [[]], calls[:before_call] }
      it { assert_equal [[]], calls[:call] }
      it { assert_equal [[]], calls[:after_call] }
      it { assert_equal [[job]], calls[:complete] }
    end

    context "when the job wrap returns a falsy value" do
      let(:job1) { OpenStruct.new(group_id: 1, id: 1, call: true) }
      let(:job2) { OpenStruct.new(group_id: 1, id: 2, call: true) }

      before do
        [job1, job2].each do |job|
          # Simulates a user #wrap that yields but returns nil (e.g. ends with an assignment or
          # a logger call) - a documented public API with no truthiness requirement
          job.stubs(:wrap).yields.returns(nil)
          job.stubs(:before_call)
          job.stubs(:call).with { |*args| calls[job.id] << args }
          job.stubs(:after_call)
        end

        queue << job1
        Thread.pass
        sleep(0.05)
      end

      it "keeps the worker alive and processes subsequent jobs" do
        assert_same true, worker.alive?

        queue << job2
        sleep(0.05)

        assert_equal 1, calls[job2.id].size
        assert_empty deregistered
      end
    end

    context "when nil is pushed to the queue (pool downscaling)" do
      let(:downscale_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
      let(:downscale_deregistered) { [] }
      let(:downscale_completed) { [] }
      let(:downscale_pool) do
        stub(size: 5).responds_like_instance_of(Karafka::Processing::WorkersPool)
      end

      let(:worker_with_pool) do
        described_class.new(downscale_queue, downscale_pool).tap do |w|
          w.async_call("spec.worker.downscale")
        end
      end

      before do
        downscale_pool.stubs(:deregister).with { |*args| downscale_deregistered << args }
        downscale_queue.stubs(:complete).with { |*args| downscale_completed << args }
        downscale_queue.pool = downscale_pool
        # Read before the threads start: `let` is not thread safe in Minitest
        downscale_deregistered
        worker_with_pool
      end

      after do
        downscale_queue.close
        worker_with_pool.join
      end

      it "deregisters from the pool and stops the loop" do
        downscale_queue << nil
        sleep(0.1)

        assert_equal [[worker_with_pool]], downscale_deregistered
        assert_empty downscale_completed
        assert_same false, worker_with_pool.alive?
      end
    end

    context "when an error occurs in the worker" do
      let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true) }

      let(:detected_errors) do
        errors = []
        Karafka.monitor.subscribe("error.occurred") { |occurred| errors << occurred }
        errors
      end

      let(:completions) do
        completions = []
        Karafka.monitor.subscribe("worker.completed") { |event| completions << event }
        completions
      end

      before do
        job.stubs(:wrap).yields
        job.stubs(:before_call).raises(StandardError)

        detected_errors
        completions

        queue << job
        Thread.pass
        sleep(0.05)
      end

      it "expect to instrument on it" do
        assert_equal "error.occurred", detected_errors[0].id
        assert_equal "worker.process.error", detected_errors[0].payload[:type]
      end

      it "expect to publish completion even despite error" do
        assert_equal "worker.completed", completions[0].id
      end

      it "expect to keep the worker alive and processing subsequent jobs" do
        assert_same true, worker.alive?

        ok_job = OpenStruct.new(group_id: 1, id: 2, call: true)
        ok_job.stubs(:wrap).yields
        ok_job.stubs(:before_call)
        ok_job.stubs(:call).with { |*args| calls[:ok_call] << args }
        ok_job.stubs(:after_call)

        queue << ok_job
        sleep(0.05)

        assert_equal 1, calls[:ok_call].size
        assert_empty deregistered
      end
    end
  end
end
