# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

describe_current do
  let(:close_calls) { [] }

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

      it { assert_equal({ enqueued: 0, busy: 0, waiting: 0 }, queue.statistics) }
    end

    context "when the queue is not closed" do
      before { queue << job1 }

      it { assert_equal({ busy: 1, enqueued: 0, waiting: 0 }, queue.statistics) }
    end

    context "when we want to add a job from a group that is in processing" do
      let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

      before { queue << job1 }

      it { assert_raises(expected_error) { queue << job1 } }
    end

    context "when we want to add a job from a group that is not in processing" do
      before { queue << job1 }

      it { queue << job2 }
      it { assert_equal({ busy: 1, enqueued: 0, waiting: 0 }, queue.statistics) }

      context "when all workers are busy" do
        before { 10.times { queue << job_n.call } }

        it { assert_equal({ busy: 5, enqueued: 6, waiting: 0 }, queue.statistics) }
      end
    end
  end

  describe "#pop" do
    before { queue << job1 }

    it { assert_equal job1, queue.pop }
    it { assert_equal({ busy: 1, enqueued: 0, waiting: 0 }, queue.statistics) }
  end

  describe "#complete" do
    before do
      queue << job1
      queue << job2
    end

    context "when there is a job in the queue and we mark it as completed" do
      before { queue.complete(queue.pop) }

      it { assert_equal({ busy: 1, enqueued: 0, waiting: 0 }, queue.statistics) }
    end

    context "when there are more jobs than concurrency and we complete" do
      before do
        8.times { queue << job_n.call }

        queue.complete(queue.pop)
      end

      it { assert_equal({ busy: 5, enqueued: 4, waiting: 0 }, queue.statistics) }
    end
  end

  describe "#clear" do
    before do
      queue << job1
      queue << job2
    end

    it "expect to clear a given group only" do
      before = queue.statistics.dup
      queue.clear(job1.group_id)

      assert_equal before, queue.statistics
    end

    context "when another subscription group holds an async lock" do
      let(:group_a) { SecureRandom.uuid }
      let(:group_b) { SecureRandom.uuid }

      before do
        queue.register(group_a)
        queue.register(group_b)
        queue.lock_async(group_a, SecureRandom.uuid)
        queue.lock_async(group_b, SecureRandom.uuid)
      end

      it "expect clearing one group to keep the other group's async lock in effect" do
        queue.clear(group_a)

        assert_same false, queue.empty?(group_b)
      end
    end
  end

  describe "#lock" do
    context "when we lock a job" do
      before { queue.lock(job1) }

      it { assert_equal({ busy: 0, enqueued: 0, waiting: 1 }, queue.statistics) }

      context "when we try to lock the same job twice" do
        let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

        it { assert_raises(expected_error) { queue.lock(job1) } }
      end
    end
  end

  describe "#unlock" do
    context "when we unlock a job" do
      before do
        queue.lock(job1)
        queue.unlock(job1)
      end

      it { assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics) }

      context "when we try to unlock the same job twice" do
        let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

        it { assert_raises(expected_error) { queue.unlock(job1) } }
      end
    end

    context "when the group was already cleared (recovery raced with a locked job)" do
      let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

      before do
        queue.lock(job1)
        queue.clear(job1.group_id)
      end

      it "expect not to over-decrement waiting on top of what #clear already accounted for" do
        assert_raises(expected_error) { queue.unlock(job1) }
        assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics)
      end
    end
  end

  describe "#lock_async" do
    let(:subscription_group_id) { SecureRandom.uuid }
    let(:id) { SecureRandom.uuid }

    before { queue.register(subscription_group_id) }

    context "when we lock" do
      before { queue.lock_async(subscription_group_id, id) }

      it { assert_same false, queue.empty?(subscription_group_id) }

      it "expect not to impact statistics" do
        assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics)
      end

      context "when we try to lock the same job twice" do
        it { queue.lock_async(subscription_group_id, id) }
      end
    end

    context "when we lock with a timeout and it passes" do
      before do
        queue.register(subscription_group_id)
        queue.lock_async(subscription_group_id, id, timeout: 100)
      end

      it "expect to finish after a timeout tick and wait time" do
        queue.wait(subscription_group_id)
      end
    end
  end

  describe "#unlock_async" do
    context "when we unlock a group" do
      before do
        queue.register(1)
        queue.lock_async(1, 1)
        queue.unlock_async(1, 1)
      end

      it { assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics) }

      context "when we try to unlock the same job twice" do
        let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

        it { assert_raises(expected_error) { queue.unlock_async(1, 1) } }
      end
    end

    context "when the group was already cleared (recovery raced with an async lock)" do
      let(:expected_error) { Karafka::Errors::JobsQueueSynchronizationError }

      before do
        queue.register(1)
        queue.lock_async(1, 1)
        queue.clear(1)
      end

      it "expect to raise consistently with #unlock in the same scenario, not touch waiting" do
        assert_raises(expected_error) { queue.unlock_async(1, 1) }
        assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics)
      end
    end
  end

  describe "#close" do
    context "when queues are closed already" do
      before { internal_queue.close }

      it { queue.close }

      it "expect not to close internal queue again" do
        internal_queue.stubs(:close).with { |*args| close_calls << args }
        queue.close
        assert_equal [], close_calls
      end
    end

    context "when queue is not yet closed" do
      it { queue.close }

      it "expect close internal queue" do
        internal_queue.stubs(:close).with { |*args| close_calls << args }
        queue.close
        assert_equal 1, close_calls.size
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

    context "when we have to wait for an async lock" do
      let(:thread) do
        Thread.new do
          sleep(0.01)
          queue.unlock_async(1, 1)
        end
      end

      before do
        queue.register(1)

        thread
        queue.lock_async(1, 1)
      end

      after { thread.join }

      it "expect to pass until no longer needing to wait" do
        queue.wait(1)
      end
    end

    context "when async locking was used before but this group is currently unlocked" do
      before do
        queue.register(1)
        # @async_locking stays true process-wide once any group has locked async, even after
        # this lock is released - the exact condition that used to skip draining
        queue.lock_async(1, :temp)
        queue.unlock_async(1, :temp)
      end

      it "still drains the semaphore via #wait even though #wait? is false from the start" do
        50.times { queue.tick(1) }

        semaphore = queue.instance_variable_get(:@semaphores).fetch(1)
        assert_operator semaphore.size, :>, 0

        queue.wait(1)

        assert_equal 0, semaphore.size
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

    context "when only non-blocking jobs are processed and no async lock is held" do
      before do
        queue.register(3)
        queue << OpenStruct.new(group_id: 3, id: 1, call: true, non_blocking?: true)
      end

      it "still drains ticks accumulated via #wait even though #wait? never blocks" do
        50.times { queue.tick(3) }

        semaphore = queue.instance_variable_get(:@semaphores).fetch(3)
        assert_equal 50, semaphore.size

        queue.wait(3)

        assert_equal 0, semaphore.size
      end
    end

    %i[<< lock].each do |add_method|
      context "when another thread uses the queue while wait checks a job added with ##{add_method}" do
        let(:job) { OpenStruct.new(group_id: 2, id: 1, call: true) }
        let(:readers) { [] }
        let(:blocked) { [] }

        before do
          jobs_queue = queue
          started = readers
          results = blocked

          job.define_singleton_method(:non_blocking?) do
            reader = Thread.new { jobs_queue.statistics }
            started << reader

            100.times do
              break if reader.status == "sleep" || !reader.alive?

              sleep(0.01)
            end

            results << (reader.status == "sleep")

            true
          end

          queue.public_send(add_method, job)
        end

        after { readers.each(&:join) }

        it "expect the other thread to wait until the check is done" do
          queue.wait(job.group_id)

          assert_equal [true], blocked
        end
      end
    end

    context "when another thread locks async while wait reads the async locks" do
      let(:probe_state) { { armed: false, calls: 0, blocked: [], readers: [] } }

      # The group id #hash hook fires the probe from inside the @locks[group] lookup of
      # the read: the only public entry into the read itself. Armed only around #wait,
      # the calls are the semaphore fetch, the #wait? in_processing, in_waiting and
      # #locked_async? lookups, then the pinned read (the 5th)
      let(:group) do
        state = probe_state
        jobs_queue = queue

        count = lambda do |object|
          state[:calls] += 1

          if state[:calls] == 5
            writer = Thread.new { jobs_queue.lock_async(object, :other, timeout: 100) }
            state[:readers] << writer

            100.times do
              break if writer.status == "sleep" || !writer.alive?

              sleep(0.01)
            end

            state[:blocked] << (writer.status == "sleep")
          end
        end

        Object.new.tap do |object|
          object.define_singleton_method(:hash) do
            count.call(object) if state[:armed]

            1
          end
        end
      end

      before do
        queue.register(group)
        queue.lock_async(group, :keep, timeout: 300)
      end

      after { probe_state[:readers].each(&:join) }

      it "expect the other thread to wait until the locks read is done" do
        probe_state[:armed] = true
        queue.wait(group)

        assert_equal [true], probe_state[:blocked]
      end
    end

    context "when several threads keep adding async locks while a listener thread waits" do
      # The JRuby race shape: #wait reads the group locks Hash while #lock_async inserts
      # into it. MRI's GVL hides the mutation race, so this case is the specs_jruby cover
      # for the Hash copy itself; the #hash-hook case above pins the lookup on MRI
      let(:group) { 7 }
      let(:state) { { stop: false } }
      let(:threads) { [] }

      before do
        queue.register(group)
        queue.lock_async(group, :keep, timeout: 30_000)
      end

      after do
        state[:stop] = true
        queue.clear(group)
        threads.each { |thread| thread.join(5) if thread.alive? }
      end

      it "expect the wait loop and the writers to finish without raising" do
        # Read before the threads start: `let` is not thread safe in Minitest
        state
        threads << Thread.new { queue.wait(group) }

        3.times do |index|
          threads << Thread.new do
            counter = 0

            until state[:stop]
              counter += 1
              queue.lock_async(group, "#{index}-#{counter}", timeout: 1)
            end
          end
        end

        sleep(2)
        state[:stop] = true
        queue.unlock_async(group, :keep)
        threads.each { |thread| refute_nil thread.join(10) }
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

      before { queue.register(group_id) }

      it "expect not to wait" do
        queue.wait(group_id)
      end
    end
  end

  describe "#statistics" do
    context "when there are no jobs" do
      it { assert_equal({ busy: 0, enqueued: 0, waiting: 0 }, queue.statistics) }
    end

    context "when there are jobs from one group" do
      let(:job1) { OpenStruct.new(group_id: 1, id: 1, call: true) }
      let(:job2) { OpenStruct.new(group_id: 1, id: 2, call: true) }

      before do
        queue << job1
        queue << job2
      end

      it { assert_equal({ busy: 2, enqueued: 0, waiting: 0 }, queue.statistics) }
    end

    context "when there are jobs from multiple groups" do
      before do
        queue << job1
        queue << job2
      end

      it { assert_equal({ busy: 2, enqueued: 0, waiting: 0 }, queue.statistics) }
    end
  end

  describe "#in_processing" do
    before { queue << job1 }

    it "expect to return a frozen snapshot" do
      assert_predicate queue.in_processing, :frozen?
    end

    it "expect to return a copy that later enqueued jobs do not change" do
      snapshot = queue.in_processing
      queue << job2

      assert_equal [job1], snapshot[2]
      assert_equal [job1, job2], queue.in_processing[2]
    end
  end

  describe "#empty?" do
    let(:job) { OpenStruct.new(group_id: 1, id: 1, call: true) }

    before { queue.register(1) }

    context "when there are no jobs at all" do
      it { assert_same true, queue.empty?(1) }
    end

    context "when there are no jobs but async lock has been added" do
      before { queue.lock_async(1, 1) }

      it { assert_same false, queue.empty?(1) }
    end

    context "when there are jobs from a different subscription group" do
      before { queue << job }

      it { assert_same true, queue.empty?(2) }
    end

    context "when there are jobs from our subscription group" do
      before { queue << job }

      it { assert_same false, queue.empty?(job.group_id) }
    end

    context "when there are jobs from our subscription group and locks" do
      before do
        queue << job
        queue.lock_async(1, 1)
      end

      it { assert_same false, queue.empty?(job.group_id) }
    end
  end
end
