# frozen_string_literal: true

RSpec.describe_current do
  subject(:queue) { described_class.new }

  let(:job1) { job_n.call }
  let(:job2) { job_n.call }
  let(:internal_queue) { Queue.new }
  let(:job_n) do
    -> { OpenStruct.new(group_id: 2, id: SecureRandom.uuid, call: true, non_blocking?: false) }
  end

  let(:pool) { instance_double(Karafka::Processing::WorkersPool, size: 5) }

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

      it { expect(queue.statistics).to eq(enqueued: 0, busy: 0) }
    end

    context "when the queue is not closed" do
      before { queue << job1 }

      it { expect(queue.statistics).to eq(busy: 1, enqueued: 0) }
    end

    context "when we want to add a job from a group that is in processing" do
      let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

      before { queue << job1 }

      it { expect { queue << job1 }.to raise_error(expected_error) }
    end

    context "when we want to add a job from a group that is not in processing" do
      before { queue << job1 }

      it { expect { queue << job2 }.not_to raise_error }
      it { expect(queue.statistics).to eq(busy: 1, enqueued: 0) }

      context "when all workers are busy" do
        before { 10.times { queue << job_n.call } }

        it { expect(queue.statistics).to eq(busy: 5, enqueued: 6) }
      end
    end
  end

  describe "<< with nil (pool downscaling)" do
    it "fast-tracks nil to the raw queue bypassing statistics" do
      queue << nil
      expect(internal_queue.pop).to be_nil
      expect(queue.statistics).to eq(busy: 0, enqueued: 0)
    end

    context "when queue is closed" do
      before { queue.close }

      it "does not push anything" do
        expect { queue << nil }.not_to raise_error
      end
    end
  end

  describe "#pop" do
    before { queue << job1 }

    it { expect(queue.pop).to eq(job1) }
    it { expect(queue.statistics).to eq(busy: 1, enqueued: 0) }
  end

  describe "#complete" do
    before do
      queue << job1
      queue << job2
    end

    context "when there is a job in the queue and we mark it as completed" do
      before { queue.complete(queue.pop) }

      it { expect(queue.statistics).to eq(busy: 1, enqueued: 0) }
    end

    context "when there are more jobs than concurrency and we complete" do
      before do
        8.times { queue << job_n.call }

        queue.complete(queue.pop)
      end

      it { expect(queue.statistics).to eq(busy: 5, enqueued: 4) }
    end
  end

  describe "#clear" do
    before do
      queue << job1
      queue << job2
    end

    it "expect to clear a given group only" do
      expect { queue.clear(job1.group_id) }.not_to change(queue, :statistics)
    end
  end

  describe "#close" do
    context "when queues are closed already" do
      before { internal_queue.close }

      it { expect { queue.close }.not_to raise_error }

      it "expect not to close internal queue again" do
        allow(internal_queue).to receive(:close)
        queue.close
        expect(internal_queue).not_to have_received(:close)
      end
    end

    context "when queue is not yet closed" do
      it { expect { queue.close }.not_to raise_error }

      it "expect close internal queue" do
        allow(internal_queue).to receive(:close)
        queue.close
        expect(internal_queue).to have_received(:close)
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
        expect(Time.now.to_f - started_at).to be >= 1
      end
    end

    context "when we have non blocking jobs in the queue only" do
      before { queue << OpenStruct.new(group_id: 1, id: 1, call: true, non_blocking?: true) }

      it "expect not to block" do
        queue.wait(job1.group_id)
      end
    end

    context "when Karafka is stopping and the queue is empty" do
      before { allow(Karafka::App).to receive(:stopping?).and_return(true) }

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
        allow(Karafka::App).to receive(:stopping?).and_return(true)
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

        expect(queue.in_processing).not_to have_key(group_id)
      end
    end

    context "when another thread uses the queue while wait checks the jobs" do
      let(:job) { OpenStruct.new(group_id: 2, id: 1, call: true) }
      let(:readers) { [] }
      let(:blocked) { [] }

      before do
        allow(job).to receive(:non_blocking?) do
          reader = Thread.new { queue.statistics }
          readers << reader

          100.times do
            break if reader.status == "sleep" || !reader.alive?

            sleep(0.01)
          end

          blocked << (reader.status == "sleep")

          true
        end

        queue << job
      end

      after { readers.each(&:join) }

      it "expect the other thread to wait until the check is done" do
        queue.wait(job.group_id)

        expect(blocked).to eq([true])
      end
    end
  end

  describe "#statistics" do
    context "when there are no jobs" do
      it { expect(queue.statistics).to eq(busy: 0, enqueued: 0) }
    end

    context "when there are jobs from one group" do
      let(:job1) { OpenStruct.new(group_id: 1, id: 1, call: true) }
      let(:job2) { OpenStruct.new(group_id: 1, id: 2, call: true) }

      before do
        queue << job1
        queue << job2
      end

      it { expect(queue.statistics).to eq(busy: 2, enqueued: 0) }
    end

    context "when there are jobs from multiple groups" do
      before do
        queue << job1
        queue << job2
      end

      it { expect(queue.statistics).to eq(busy: 2, enqueued: 0) }
    end
  end

  describe "#empty?" do
    let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true) }

    context "when there are no jobs at all" do
      it { expect(queue.empty?(1)).to be(true) }
    end

    context "when there are jobs from a different subscription group" do
      before { queue << job }

      it { expect(queue.empty?(2)).to be(true) }
    end

    context "when there are jobs from our subscription group" do
      before { queue << job }

      it { expect(queue.empty?(job.group_id)).to be(false) }
    end
  end

  describe "dynamic concurrency via pool" do
    let(:pool) { instance_double(Karafka::Processing::WorkersPool, size: 2) }

    before { queue.pool = pool }

    it "uses pool size for busy/enqueued tracking" do
      3.times { queue << job_n.call }
      expect(queue.statistics).to eq(busy: 2, enqueued: 1)
    end
  end
end
