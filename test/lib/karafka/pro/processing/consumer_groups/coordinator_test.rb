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
  let(:coordinator) { described_class.new(topic, partition, pause_tracker) }

  let(:topic) { build(:routing_topic) }
  let(:partition) { 0 }
  let(:pause_tracker) { build(:time_trackers_pause) }
  let(:last_message) { build(:messages_message) }
  let(:messages) { [last_message] }
  let(:consumer) { stub(messages: messages).responds_like_instance_of(Karafka::BaseConsumer) }

  it { assert_operator described_class, :<, Karafka::Processing::ConsumerGroups::Coordinator }
  it { assert_same false, coordinator.collapsed? }

  before { coordinator.start(messages) }

  describe "#start" do
    context "when we start in a non-collapsed state" do
      before { coordinator.start(messages) }

      it { assert_same false, coordinator.collapsed? }
    end

    context "when we start in a collapsed state that lapses" do
      before do
        coordinator.failure!(consumer, StandardError.new)
        coordinator.start(messages)
      end

      it { assert_same true, coordinator.collapsed? }
    end

    context "when we start in a collapsed state that does not lapse" do
      before do
        coordinator.failure!(consumer, StandardError.new)
        coordinator.start([build(:messages_message)])
      end

      it { assert_same false, coordinator.collapsed? }
    end
  end

  describe "#start_eofed" do
    before do
      pause_tracker.pause
      coordinator.manual_pause
      coordinator.manual_seek
      coordinator.start_eofed
    end

    it { assert_same false, coordinator.manual_pause? }
    it { assert_same true, coordinator.manual_seek? }
  end

  describe "#eofed_pause?" do
    it { assert_same false, coordinator.eofed_pause? }

    context "when paused for #eofed" do
      before do
        pause_tracker.pause(50_000)
        coordinator.start_eofed
      end

      it { assert_same true, coordinator.eofed_pause? }

      it "expect not to be for any other pause" do
        pause_tracker.pause(60_000)

        assert_same false, coordinator.eofed_pause?
      end

      it "expect not to be after the pause ended" do
        pause_tracker.resume

        assert_same false, coordinator.eofed_pause?
      end
    end
  end

  describe "#finish_eofed" do
    let(:yielded) { [] }

    before do
      2.times { coordinator.increment(:eofed) }
      pause_tracker.pause(50_000)
      coordinator.start_eofed
    end

    it "expect to end the pause only after the last job" do
      coordinator.finish_eofed { yielded << true }

      assert_empty yielded
      assert_same true, pause_tracker.paused?
      assert_same false, coordinator.skip_eof!

      coordinator.finish_eofed { yielded << true }

      assert_equal [true], yielded
      assert_same false, pause_tracker.paused?
    end

    it "expect to keep a different pause" do
      pause_tracker.pause(60_000)
      2.times { coordinator.finish_eofed { yielded << true } }

      assert_empty yielded
      assert_same true, pause_tracker.paused?
      assert_same false, coordinator.skip_eof!
    end

    it "expect to release all the jobs but keep the pause when done before the last job" do
      coordinator.finish_eofed { yielded << true }
      Karafka::App.stubs(:done?).returns(true)
      coordinator.finish_eofed { yielded << true }

      assert_empty yielded
      assert_same true, pause_tracker.paused?
      assert_same false, coordinator.skip_eof!
      assert_raises(Karafka::Errors::InvalidCoordinatorStateError) { coordinator.decrement(:eofed) }
    end
  end

  describe "#skip_eof!" do
    let(:finish) do
      coordinator.increment(:eofed)
      pause_tracker.pause
      coordinator.start_eofed
      coordinator.finish_eofed { nil }
    end

    it { assert_same false, coordinator.skip_eof! }

    it "expect to skip only one eof after #eofed" do
      finish

      assert_same true, coordinator.skip_eof!
      assert_same false, coordinator.skip_eof!
    end

    it "expect not to skip any when messages came first" do
      finish
      coordinator.start(messages)

      assert_same false, coordinator.skip_eof!
    end

    it "expect to skip when the seek was before #eofed" do
      coordinator.seek_applied
      finish

      assert_same true, coordinator.skip_eof!
    end

    it "expect not to skip after a seek during #eofed" do
      coordinator.increment(:eofed)
      pause_tracker.pause
      coordinator.start_eofed
      coordinator.seek_applied
      coordinator.finish_eofed { nil }

      assert_same false, coordinator.skip_eof!
    end
  end

  describe "#finished?" do
    context "when no jobs are running" do
      it { assert_same true, coordinator.finished? }
    end

    context "when there are running consume jobs" do
      before { coordinator.increment(:consume) }

      it { assert_same false, coordinator.finished? }
    end

    context "when there are running non-consume jobs" do
      before { coordinator.increment(:revoked) }

      it { assert_same true, coordinator.finished? }
    end
  end

  describe "#filtered?" do
    context "when not filtered" do
      it { assert_same false, coordinator.filtered? }
    end
  end

  describe "#on_enqueued" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        yielded = []
        coordinator.on_enqueued { |*args| yielded << args }

        assert_equal [[last_message]], yielded
      end
    end

    context "when executed already once" do
      before { coordinator.on_enqueued { nil } }

      it "expect not to run again" do
        yielded = []
        coordinator.on_enqueued { |*args| yielded << args }

        assert_equal [], yielded
      end
    end
  end

  describe "#on_started" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        yielded = []
        coordinator.on_started { |*args| yielded << args }

        assert_equal [[last_message]], yielded
      end
    end

    context "when executed already once" do
      before { coordinator.on_started { nil } }

      it "expect not to run again" do
        yielded = []
        coordinator.on_started { |*args| yielded << args }

        assert_equal [], yielded
      end
    end
  end

  describe "#on_finished" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        yielded = []
        coordinator.on_finished { |*args| yielded << args }

        assert_equal [[last_message]], yielded
      end
    end

    context "when executed already once" do
      before { coordinator.on_finished { nil } }

      it "expect not to run again" do
        yielded = []
        coordinator.on_finished { |*args| yielded << args }

        assert_equal [], yielded
      end
    end
  end

  describe "#failure!" do
    context "when there is a failure" do
      before { coordinator.failure!(consumer, StandardError.new) }

      it "expect not to collapse immediately after it" do
        assert_same false, coordinator.collapsed?
      end

      context "when we start again after it" do
        before { coordinator.start(messages) }

        it { assert_same true, coordinator.collapsed? }
      end
    end

    context "when another worker reaches the coordinator while the error is being tracked" do
      let(:other_consumer) { stub.responds_like_instance_of(Karafka::BaseConsumer) }
      let(:threads) { [] }
      let(:blocked) { [] }

      before do
        # Read before the threads start: `let` is not thread safe in Minitest
        other_consumer
        worker = -> { coordinator.success!(other_consumer) }
        started = threads
        results = blocked

        coordinator.errors_tracker.define_singleton_method(:<<) do |error|
          thread = Thread.new(&worker)
          started << thread

          100.times do
            break if thread.status == "sleep" || !thread.alive?

            sleep(0.01)
          end

          results << (thread.status == "sleep")
          super(error)
        end

        coordinator.failure!(consumer, StandardError.new)
        threads.each(&:join)
      end

      it "expect to track the error under the coordinator lock" do
        assert_equal [true], blocked
      end
    end

    context "when many virtual partitions fail at the same time" do
      let(:threads_count) { 8 }
      let(:failures_per_thread) { 1_000 }
      let(:errors) { [ArgumentError, KeyError, IOError] }

      before do
        # Read before the threads start: `let` is not thread safe in Minitest
        [failures_per_thread, errors]
        gate = Queue.new

        threads = Array.new(threads_count) do |index|
          vp_consumer = stub.responds_like_instance_of(Karafka::BaseConsumer)

          Thread.new do
            gate.pop

            failures_per_thread.times do |count|
              coordinator.failure!(vp_consumer, errors[(index + count) % errors.size].new)
            end
          end
        end

        threads_count.times { gate << true }
        threads.each(&:join)
      end

      it "expect to count every error" do
        assert_equal threads_count * failures_per_thread, coordinator.errors_tracker.size
      end

      it "expect not to exceed the errors storage limit" do
        assert_equal 100, coordinator.errors_tracker.all.size
      end
    end
  end

  describe "#active_within?" do
    before do
      coordinator.start(messages)
      sleep(0.1)
    end

    context "when the coordinator is active within the specified interval" do
      it "returns true" do
        assert_same true, coordinator.active_within?(200)
      end
    end

    context "when the coordinator was active just before the specified interval" do
      let(:now) { [1_000.0] }

      before do
        current = now
        coordinator.define_singleton_method(:monotonic_now) { current.first }
        coordinator.increment(:consume)
        coordinator.decrement(:consume)
        now[0] = 1_199.0
      end

      it "returns true for the edge of the time frame" do
        assert_same true, coordinator.active_within?(200)
      end
    end

    context "when the coordinator was not active within the specified interval" do
      before { sleep(0.5) }

      it "returns false" do
        assert_same false, coordinator.active_within?(200)
      end
    end

    context "when there has been no recent activity" do
      it "returns false" do
        assert_same false, coordinator.active_within?(100)
      end
    end

    context "when the coordinator is active at the time of checking" do
      before { coordinator.start(messages) }

      it "returns true" do
        assert_same true, coordinator.active_within?(1_000)
      end
    end

    context "when a job runs longer than the specified interval" do
      let(:now) { [1_000.0] }

      before do
        current = now
        coordinator.define_singleton_method(:monotonic_now) { current.first }
        coordinator.increment(:periodic)
        now[0] = 10_000.0
      end

      it "returns true" do
        assert_same true, coordinator.active_within?(200)
      end
    end

    context "when a job runs longer than the specified interval beside a finished later job" do
      let(:now) { [1_000.0] }

      before do
        current = now
        coordinator.define_singleton_method(:monotonic_now) { current.first }
        coordinator.increment(:consume)
        coordinator.increment(:periodic)
        coordinator.decrement(:periodic)
        now[0] = 10_000.0
      end

      it "returns true" do
        assert_same true, coordinator.active_within?(200)
      end
    end

    context "when all jobs finished before the specified interval" do
      let(:now) { [1_000.0] }

      before do
        current = now
        coordinator.define_singleton_method(:monotonic_now) { current.first }
        coordinator.increment(:periodic)
        coordinator.decrement(:periodic)
        now[0] = 10_000.0
      end

      it "returns false" do
        assert_same false, coordinator.active_within?(200)
      end
    end
  end
end
