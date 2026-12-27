# frozen_string_literal: true

describe_current do
  let(:queue) { described_class.new }
  let(:job1) { job_n.call }
  let(:job2) { job_n.call }
  let(:internal_queue) { Queue.new }
  let(:job_n) do
    -> { OpenStruct.new(group_id: 2, id: SecureRandom.uuid, call: true, non_blocking?: false) }
  end

  let(:pool) { stub(size: 5).responds_like_instance_of(Karafka::Processing::WorkersPool) }

  before do
    queue.pool = pool
    queue.instance_variable_set(:@queue, internal_queue)
    queue.register(job1.group_id)
    queue.register(job2.group_id)
  end

  describe "#<<" do
    context "when queue is closed" do
      before do
        queue.close
        queue << job1
      end

      it { assert_equal({ enqueued: 0, busy: 0 }, queue.statistics) }
    end

    context "when the queue is not closed" do
      before { queue << job1 }

      it { assert_equal({ busy: 1, enqueued: 0 }, queue.statistics) }
    end

    context "when we want to add a job from a group that is in processing" do
      let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

      before { queue << job1 }

      it { assert_raises(expected_error) { queue << job1 } }
    end

    context "when we want to add a job from a group that is not in processing" do
      before { queue << job1 }

      it { queue << job2 }
      it { assert_equal({ busy: 1, enqueued: 0 }, queue.statistics) }

      context "when all workers are busy" do
        before { 10.times { queue << job_n.call } }

        it { assert_equal({ busy: 5, enqueued: 6 }, queue.statistics) }
      end
    end
  end

  describe "<< with nil (pool downscaling)" do
    it "fast-tracks nil to the raw queue bypassing statistics" do
      queue << nil

      assert_nil internal_queue.pop
      assert_equal({ busy: 0, enqueued: 0 }, queue.statistics)
    end

    context "when queue is closed" do
      before { queue.close }

      it "does not push anything" do
        queue << nil
      end
    end
  end

  describe "#pop" do
    before { queue << job1 }

    it { assert_equal job1, queue.pop }
    it { assert_equal({ busy: 1, enqueued: 0 }, queue.statistics) }
  end

  describe "#complete" do
    before do
      queue << job1
      queue << job2
    end

    context "when there is a job in the queue and we mark it as completed" do
      before { queue.complete(queue.pop) }

      it { assert_equal({ busy: 1, enqueued: 0 }, queue.statistics) }
    end

    context "when there are more jobs than concurrency and we complete" do
      before do
        8.times { queue << job_n.call }

        queue.complete(queue.pop)
      end

      it { assert_equal({ busy: 5, enqueued: 4 }, queue.statistics) }
    end
  end

  describe "#clear" do
    before do
      queue << job1
      queue << job2
    end

    it "expect to clear a given group only" do
      statistics = queue.statistics

      queue.clear(job1.group_id)

      assert_equal statistics, queue.statistics
    end
  end

  describe "#close" do
    context "when queues are closed already" do
      before { internal_queue.close }

      it { queue.close }

      it "expect not to close internal queue again" do
        internal_queue.expects(:close).never

        queue.close
      end
    end

    context "when queue is not yet closed" do
      it { queue.close }

      it "expect close internal queue" do
        internal_queue.expects(:close)

        queue.close
      end
    end
  end

  # Each of those specs would hang forever if something would be wrong, that's why we can easily
  # just run and see if finished. No need for assertions.
  describe "#wait" do
    context "when we do not have to wait" do
      it "expect not to pass on the thread execution" do
        queue.wait(job1.group_id)
      end
    end

    context "when we have to wait for a job" do
      let(:thread) do
        Thread.new do
          sleep(0.01)
          queue.complete(job1)
        end
      end

      before do
        thread
        queue << job1
      end

      after { thread.join }

      it "expect to pass until no longer needing to wait" do
        queue.wait(job1.group_id)
      end
    end

    context "when we have to wait and tick runs" do
      let(:thread1) do
        Thread.new do
          sleep(0.1)
          10.times { queue.tick(job1.group_id) }
        end
      end

      let(:thread2) do
        Thread.new do
          sleep(1)
          queue.complete(job1)
        end
      end

      let(:started_at) { Time.now.to_f }

      before do
        queue << job1

        started_at
        thread1
        thread2
      end

      after do
        thread1.join
        thread2.join
      end

      # tick should not allow for wait skipping, it should just trigger a re-check
      it "expect not to pass until the queue is actually closed" do
        queue.wait(job1.group_id)

        assert_operator Time.now.to_f - started_at, :>=, 1
      end
    end

    context "when we have non blocking jobs in the queue only" do
      before { queue << OpenStruct.new(group_id: 1, id: 1, call: true, non_blocking?: true) }

      it "expect not to block" do
        queue.wait(job1.group_id)
      end
    end

    context "when Karafka is stopping and the queue is empty" do
      before { Karafka::App.stubs(:stopping?).returns(true) }

      it "expect not to wait" do
        queue.wait(job1.group_id)
      end
    end

    context "when Karafka is stopping and the queue is not empty" do
      let(:thread) do
        Thread.new do
          sleep(0.01)
          queue.complete(job1)
        end
      end

      before do
        thread
        Karafka::App.stubs(:stopping?).returns(true)
        queue << job1
      end

      after do
        thread.join
      end

      it "expect to wait" do
        queue.wait(job1.group_id)
      end
    end

    context "when queue is closed" do
      before { queue.close }

      it "expect not to wait" do
        queue.wait(job1.group_id)
      end
    end

    context "when there are no jobs of a given group" do
      let(:group_id) { SecureRandom.hex(6) }

      it "expect not to wait" do
        queue.wait(group_id)
      end

      it "expect not to start tracking this group" do
        queue.wait(group_id)

        assert_same false, queue.in_processing.key?(group_id)
      end
    end

    context "when another thread uses the queue while wait checks the jobs" do
      let(:job) { OpenStruct.new(group_id: 2, id: 1, call: true) }
      let(:readers) { [] }
      let(:blocked) { [] }

      before do
        job.stubs(:non_blocking?).with do
          reader = Thread.new { queue.statistics }
          readers << reader

          100.times do
            break if reader.status == "sleep" || !reader.alive?

            sleep(0.01)
          end

          blocked << (reader.status == "sleep")

          true
        end.returns(true)

        queue << job
      end

      after { readers.each(&:join) }

      it "expect the other thread to wait until the check is done" do
        queue.wait(job.group_id)

        assert_equal [true], blocked
      end
    end
  end

  describe "#statistics" do
    context "when there are no jobs" do
      it { assert_equal({ busy: 0, enqueued: 0 }, queue.statistics) }
    end

    context "when there are jobs from one group" do
      let(:job1) { OpenStruct.new(group_id: 1, id: 1, call: true) }
      let(:job2) { OpenStruct.new(group_id: 1, id: 2, call: true) }

      before do
        queue << job1
        queue << job2
      end

      it { assert_equal({ busy: 2, enqueued: 0 }, queue.statistics) }
    end

    context "when there are jobs from multiple groups" do
      before do
        queue << job1
        queue << job2
      end

      it { assert_equal({ busy: 2, enqueued: 0 }, queue.statistics) }
    end
  end

  describe "#empty?" do
    let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true) }

    context "when there are no jobs at all" do
      it { assert_same true, queue.empty?(1) }
    end

    context "when there are jobs from a different subscription group" do
      before { queue << job }

      it { assert_same true, queue.empty?(2) }
    end

    context "when there are jobs from our subscription group" do
      before { queue << job }

      it { assert_same false, queue.empty?(job.group_id) }
    end
  end

  describe "dynamic concurrency via pool" do
    let(:pool) { stub(size: 2).responds_like_instance_of(Karafka::Processing::WorkersPool) }

    before { queue.pool = pool }

    it "uses pool size for busy/enqueued tracking" do
      3.times { queue << job_n.call }

      assert_equal({ busy: 2, enqueued: 1 }, queue.statistics)
    end
  end
end
