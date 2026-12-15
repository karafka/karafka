# frozen_string_literal: true

describe_current do
  let(:pool) do
    pool = described_class.new
    pool.jobs_queue = jobs_queue
    pool.scale(concurrency)
    pool
  end

  let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:concurrency) { Karafka::App.config.concurrency }
  let(:started_workers) { [] }
  let(:pushed) { [] }

  before do
    original_new = Karafka::Processing::Worker.method(:new)
    started = started_workers

    Karafka::Processing::Worker.define_singleton_method(:new) do |*args|
      original_new.call(*args).tap { |worker| started << worker }
    end
  end

  after do
    Karafka::Processing::Worker.singleton_class.remove_method(:new)

    # Join every worker the pool started, not only the ones still registered: a worker that
    # took a downscale sentinel deregisters before it instruments "worker.completed" in its
    # ensure, so joining the registered ones alone could leave that event to land in a later
    # spec that stubs the monitor.
    jobs_queue.close
    started_workers.each(&:join)
  end

  describe "#size" do
    it "returns the configured concurrency" do
      assert_equal concurrency, pool.size
    end
  end

  describe "#scale" do
    let(:up_events) do
      events = []
      Karafka.monitor.subscribe("worker.scaling.up") { |event| events << event }
      events
    end

    let(:down_events) do
      events = []
      Karafka.monitor.subscribe("worker.scaling.down") { |event| events << event }
      events
    end

    before do
      up_events
      down_events
    end

    # Keeps the real JobsQueue#<< so the workers still get the downscale sentinels
    def record_pushes
      real_push = jobs_queue.method(:<<)

      jobs_queue.stubs(:<<).with do |job|
        pushed << job
        real_push.call(job)
        true
      end
    end

    it "grows when target is above current" do
      initial = pool.size
      pool.scale(initial + 3)

      assert_equal initial + 3, pool.size
    end

    it "emits worker.scaling.up event with correct payload" do
      initial = pool.size
      pool.scale(initial + 2)
      last_event = up_events.last

      assert_equal initial, last_event.payload[:from]
      assert_equal initial + 2, last_event.payload[:to]
      assert_equal pool, last_event.payload[:workers_pool]
    end

    it "shrinks when target is below current" do
      initial = pool.size
      record_pushes
      pool.scale(initial - 2)

      assert_equal 2, pushed.count(nil)
    end

    it "emits worker.scaling.down event with correct payload" do
      initial = pool.size
      record_pushes
      pool.scale(initial - 2)

      assert_equal 1, down_events.size

      event = down_events.first

      assert_equal initial, event.payload[:from]
      assert_equal initial - 2, event.payload[:to]
    end

    it "does nothing when target equals current" do
      initial = pool.size
      record_pushes
      pool.scale(initial)

      assert_equal initial, pool.size
    end

    it "enforces minimum of 1" do
      record_pushes
      initial = pool.size
      pool.scale(0)

      assert_equal initial - 1, pushed.count(nil)
    end

    it "never shrinks below 1" do
      pool.scale(1)
      sleep(0.2)

      assert_operator pool.size, :>=, 1

      down_events.clear
      pool.scale(0)

      # Already at 1, shrink is a no-op
      assert_empty down_events
    end

    context "when downscale sentinels are still in flight (busy workers)" do
      # Swallow the sentinels so no worker ever picks them up - simulates a pool where all
      # workers are busy with long-running jobs and deregistration has not happened yet
      before { jobs_queue.stubs(:<<).with { |job| pushed << job } }

      it "does not enqueue duplicate sentinels for repeated same-target requests" do
        initial = pool.size

        pool.scale(1)
        pool.scale(1)

        assert_equal initial - 1, pushed.count(nil)
      end

      it "emits only one scaling.down event for repeated same-target requests" do
        pool.scale(1)
        pool.scale(1)

        assert_equal 1, down_events.size
      end

      it "reports the committed target in the scaling.down event payload" do
        initial = pool.size

        pool.scale(initial - 1)
        pool.scale(initial - 2)

        assert_equal initial, down_events.last.payload[:from]
        assert_equal initial - 2, down_events.last.payload[:to]
      end

      it "scales up against the committed size, not the live thread count" do
        initial = pool.size

        pool.scale(1)
        # Committed size is 1 now, so reaching 3 requires only 2 new workers even though all
        # initial threads are still alive
        pool.scale(3)

        assert_equal initial + 2, pool.size
      end
    end
  end

  describe "#deregister" do
    it "removes the worker from the pool" do
      worker = pool.alive.first
      initial = pool.size
      pool.deregister(worker)

      assert_equal initial - 1, pool.size
    end

    it "does not let shutdown deregistrations corrupt pending shrink accounting" do
      # Deregistration without any pending shrink (shutdown path) must not push the pending
      # counter below zero, which would skew future committed-size computations
      pool.deregister(pool.alive.first)

      jobs_queue.stubs(:<<).with { |job| pushed << job }
      pool.scale(pool.size - 1)

      assert_equal 1, pushed.count(nil)
    end
  end

  describe "#join" do
    it "waits for all workers to finish" do
      jobs_queue.close
      pool.join
    end
  end
end
