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

RSpec.describe_current do
  subject(:coordinator) { described_class.new(topic, partition, pause_tracker) }

  let(:topic) { build(:routing_topic) }
  let(:partition) { 0 }
  let(:pause_tracker) { build(:time_trackers_pause) }
  let(:last_message) { build(:messages_message) }
  let(:messages) { [last_message] }
  let(:consumer) { instance_double(Karafka::BaseConsumer, messages: messages) }

  it { expect(described_class).to be < Karafka::Processing::ConsumerGroups::Coordinator }
  it { expect(coordinator.collapsed?).to be(false) }

  before { coordinator.start(messages) }

  describe "#expired_dispatch_mutex" do
    it { expect(coordinator.expired_dispatch_mutex).to be_nil }

    context "when expired messages are forwarded" do
      let(:topic) do
        build(:routing_topic).tap { |topic| topic.expire_in(60_000, dispatch_to: "late_events") }
      end

      it { expect(coordinator.expired_dispatch_mutex).to be_a(Mutex) }
      it { expect(coordinator.expired_dispatch_mutex).not_to be(coordinator.shared_mutex) }
    end
  end

  describe "#start" do
    context "when we start in a non-collapsed state" do
      before { coordinator.start(messages) }

      it { expect(coordinator.collapsed?).to be(false) }
    end

    context "when we start in a collapsed state that lapses" do
      before do
        coordinator.failure!(consumer, StandardError.new)
        coordinator.start(messages)
      end

      it { expect(coordinator.collapsed?).to be(true) }
    end

    context "when we start in a collapsed state that does not lapse" do
      before do
        coordinator.failure!(consumer, StandardError.new)
        coordinator.start([build(:messages_message)])
      end

      it { expect(coordinator.collapsed?).to be(false) }
    end
  end

  describe "#finished?" do
    context "when no jobs are running" do
      it { expect(coordinator.finished?).to be(true) }
    end

    context "when there are running consume jobs" do
      before { coordinator.increment(:consume) }

      it { expect(coordinator.finished?).to be(false) }
    end

    context "when there are running non-consume jobs" do
      before { coordinator.increment(:revoked) }

      it { expect(coordinator.finished?).to be(true) }
    end
  end

  describe "#filtered?" do
    context "when not filtered" do
      it { expect(coordinator.filtered?).to be(false) }
    end
  end

  describe "#on_enqueued" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        args = [last_message]
        expect { |block| coordinator.on_enqueued(&block) }.to yield_with_args(*args)
      end
    end

    context "when executed already once" do
      before { coordinator.on_enqueued { nil } }

      it "expect not to run again" do
        expect { |block| coordinator.on_enqueued(&block) }.not_to yield_control
      end
    end
  end

  describe "#on_started" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        args = [last_message]
        expect { |block| coordinator.on_started(&block) }.to yield_with_args(*args)
      end
    end

    context "when executed already once" do
      before { coordinator.on_started { nil } }

      it "expect not to run again" do
        expect { |block| coordinator.on_started(&block) }.not_to yield_control
      end
    end
  end

  describe "#on_finished" do
    context "when executed for the first time" do
      it "expect to run with first and last message info" do
        args = [last_message]
        expect { |block| coordinator.on_finished(&block) }.to yield_with_args(*args)
      end
    end

    context "when executed already once" do
      before { coordinator.on_finished { nil } }

      it "expect not to run again" do
        expect { |block| coordinator.on_finished(&block) }.not_to yield_control
      end
    end
  end

  describe "#failure!" do
    context "when there is a failure" do
      before { coordinator.failure!(consumer, StandardError.new) }

      it "expect not to collapse immediately after it" do
        expect(coordinator.collapsed?).to be(false)
      end

      context "when we start again after it" do
        before { coordinator.start(messages) }

        it { expect(coordinator.collapsed?).to be(true) }
      end
    end

    context "when another worker reaches the coordinator while the error is being tracked" do
      let(:other_consumer) { instance_double(Karafka::BaseConsumer) }
      let(:threads) { [] }
      let(:blocked) { [] }

      before do
        allow(coordinator.errors_tracker).to receive(:<<).and_wrap_original do |original, error|
          thread = Thread.new { coordinator.success!(other_consumer) }
          threads << thread

          100.times do
            break if thread.status == "sleep" || !thread.alive?

            sleep(0.01)
          end

          blocked << (thread.status == "sleep")
          original.call(error)
        end

        coordinator.failure!(consumer, StandardError.new)
        threads.each(&:join)
      end

      it "expect to track the error under the coordinator lock" do
        expect(blocked).to eq([true])
      end
    end

    context "when many virtual partitions fail at the same time" do
      let(:threads_count) { 8 }
      let(:failures_per_thread) { 1_000 }
      let(:errors) { [ArgumentError, KeyError, IOError] }

      before do
        gate = Queue.new

        threads = Array.new(threads_count) do |index|
          vp_consumer = instance_double(Karafka::BaseConsumer)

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
        expect(coordinator.errors_tracker.size).to eq(threads_count * failures_per_thread)
      end

      it "expect not to exceed the errors storage limit" do
        expect(coordinator.errors_tracker.all.size).to eq(100)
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
        expect(coordinator.active_within?(200)).to be(true)
      end
    end

    context "when the coordinator was active just before the specified interval" do
      let(:now) { [1_000.0] }

      before do
        allow(coordinator).to receive(:monotonic_now) { now.first }
        coordinator.increment(:consume)
        coordinator.decrement(:consume)
        now[0] = 1_199.0
      end

      it "returns true for the edge of the time frame" do
        expect(coordinator.active_within?(200)).to be(true)
      end
    end

    context "when the coordinator was not active within the specified interval" do
      before { sleep(0.5) }

      it "returns false" do
        expect(coordinator.active_within?(200)).to be(false)
      end
    end

    context "when there has been no recent activity" do
      it "returns false" do
        expect(coordinator.active_within?(100)).to be(false)
      end
    end

    context "when the coordinator is active at the time of checking" do
      before { coordinator.start(messages) }

      it "returns true" do
        expect(coordinator.active_within?(1_000)).to be(true)
      end
    end

    context "when a job runs longer than the specified interval" do
      let(:now) { [1_000.0] }

      before do
        allow(coordinator).to receive(:monotonic_now) { now.first }
        coordinator.increment(:periodic)
        now[0] = 10_000.0
      end

      it "returns true" do
        expect(coordinator.active_within?(200)).to be(true)
      end
    end

    context "when a job runs longer than the specified interval beside a finished later job" do
      let(:now) { [1_000.0] }

      before do
        allow(coordinator).to receive(:monotonic_now) { now.first }
        coordinator.increment(:consume)
        coordinator.increment(:periodic)
        coordinator.decrement(:periodic)
        now[0] = 10_000.0
      end

      it "returns true" do
        expect(coordinator.active_within?(200)).to be(true)
      end
    end

    context "when all jobs finished before the specified interval" do
      let(:now) { [1_000.0] }

      before do
        allow(coordinator).to receive(:monotonic_now) { now.first }
        coordinator.increment(:periodic)
        coordinator.decrement(:periodic)
        now[0] = 10_000.0
      end

      it "returns false" do
        expect(coordinator.active_within?(200)).to be(false)
      end
    end
  end
end
