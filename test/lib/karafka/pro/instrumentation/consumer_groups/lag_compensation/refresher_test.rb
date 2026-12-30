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
  let(:read_partition_offsets_calls) { [] }

  let(:refresher) { described_class.new }
  let(:controlled_clock) { true }

  let(:client_name) { SecureRandom.hex(6) }
  let(:sg_id) { SecureRandom.hex(6) }
  let(:registry) { Karafka::Pro::Instrumentation::ConsumerGroups::LagCompensation::Registry.instance }
  let(:subscription_group) { stub(id: sg_id).responds_like_instance_of(Karafka::Routing::SubscriptionGroup) }

  let(:client) do
    stub(name: client_name).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Client)
  end

  let(:tick_event) do
    Karafka::Core::Monitoring::Event.new(
      "client.events_poll",
      caller: client,
      subscription_group: subscription_group
    )
  end

  let(:revocation_event) do
    Karafka::Core::Monitoring::Event.new(
      "rebalance.partitions_revoked",
      subscription_group: subscription_group
    )
  end

  before do
    Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 1
    Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.pause_age = 1

    @now = 1_000_000.0
    move_clock if controlled_clock

    calls = read_partition_offsets_calls
    client.define_singleton_method(:read_partition_offsets) do |request|
      calls << [request]

      request.flat_map do |topic, specs|
        specs.map { |spec| { topic: topic, partition: spec[:partition], offset: 95 } }
      end
    end
  end

  after do
    Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 0
    Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.pause_age = 30_000
    registry.evict(client_name)
  end

  def pause_event(topic: "topic", partition: 0)
    Karafka::Core::Monitoring::Event.new(
      "client.pause",
      caller: client,
      subscription_group: subscription_group,
      topic: topic,
      partition: partition
    )
  end

  def resume_event(topic: "topic", partition: 0)
    Karafka::Core::Monitoring::Event.new(
      "client.resume",
      caller: client,
      subscription_group: subscription_group,
      topic: topic,
      partition: partition
    )
  end

  # A single monotonic clock shared by the refresher (pause ages) and its internal
  # IntervalRunner (tick gating), so time advances deterministically instead of by real sleeps
  def move_clock
    refresher.stubs(:monotonic_now).returns(@now)
    Karafka::Helpers::IntervalRunner.any_instance.stubs(:monotonic_now).returns(@now)
  end

  # Advances the shared monotonic clock well past both the pause age threshold and the tick
  # interval, deterministically and without touching real time
  def age_pause
    @now += 10_000
    move_clock
  end

  describe "#on_client_events_poll" do
    context "when nothing is paused" do
      it "does not store anything" do
        refresher.on_client_events_poll(tick_event)

        assert_nil registry.fetch(client_name)
      end
    end

    context "when a partition was paused for less than the pause age" do
      it "does not store anything" do
        # First tick makes the follow-up tick due-gated, so age the state first
        refresher.on_client_events_poll(tick_event)
        age_pause

        refresher.on_client_pause(pause_event)
        refresher.on_client_events_poll(tick_event)

        assert_nil registry.fetch(client_name)
      end
    end

    context "when a partition stayed paused for at least the pause age" do
      it "queries and stores refreshed data" do
        refresher.on_client_pause(pause_event)
        age_pause
        refresher.on_client_events_poll(tick_event)

        assert_equal({ "topic" => { 0 => 95 } }, registry.fetch(client_name))
      end
    end

    context "when the refresh is not due yet" do
      before do
        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.interval = 10_000
        Karafka::App.config.internal.statistics.consumer_groups.lag_compensation.pause_age = 10_000
      end

      it "does not store anything despite a long-paused partition" do
        refresher.on_client_pause(pause_event)

        # Backdate the pause so it qualifies as long-paused despite the large interval
        state = refresher.instance_variable_get(:@states).fetch(sg_id)
        state[:paused]["topic"][0] -= 20_000

        refresher.on_client_events_poll(tick_event)

        refute_nil registry.fetch(client_name)

        registry.evict(client_name)

        # Immediate follow-up tick is within the interval window and must do nothing
        refresher.on_client_events_poll(tick_event)

        assert_nil registry.fetch(client_name)
      end
    end

    context "when querying fails" do
      before { client.stubs(:read_partition_offsets).with { |*args| read_partition_offsets_calls << args }.raises(StandardError) }

      it "does not raise and does not store anything" do
        refresher.on_client_pause(pause_event)
        age_pause

        refresher.on_client_events_poll(tick_event)
        assert_nil registry.fetch(client_name)
      end

      it "instruments the error with a dedicated type" do
        refresher.on_client_pause(pause_event)
        age_pause

        Karafka.monitor.expects(:instrument).with("error.occurred", has_entries(type: "lag_compensation.refresher.error"))

        refresher.on_client_events_poll(tick_event)
      end
    end

    context "when the process is done" do
      before { Karafka::App.stubs(:done?).returns(true) }

      it "does not query nor store anything" do
        refresher.on_client_pause(pause_event)
        age_pause
        refresher.on_client_events_poll(tick_event)

        assert_nil registry.fetch(client_name)
      end
    end
  end

  describe "#on_client_resume" do
    it "keeps the refreshed values of a resumed partition" do
      refresher.on_client_pause(pause_event)
      age_pause
      refresher.on_client_events_poll(tick_event)

      assert_equal({ "topic" => { 0 => 95 } }, registry.fetch(client_name))

      refresher.on_client_resume(resume_event)

      # Kept, so the compensator can hand over to the live statistics instead of the emitted
      # values snapping back to the frozen pre-resume ones
      assert_equal({ "topic" => { 0 => 95 } }, registry.fetch(client_name))
    end

    it "stops refreshing a resumed partition" do
      refresher.on_client_pause(pause_event)
      age_pause
      refresher.on_client_events_poll(tick_event)
      refresher.on_client_resume(resume_event)

      # Nothing stays paused, so the follow-up tick must not query the resumed partition again
      age_pause
      refresher.on_client_events_poll(tick_event)

      assert_equal 1, read_partition_offsets_calls.size
    end

    it "keeps the data of both resumed and still paused partitions" do
      refresher.on_client_pause(pause_event(partition: 0))
      refresher.on_client_pause(pause_event(partition: 1))
      age_pause

      refresher.on_client_events_poll(tick_event)
      refresher.on_client_resume(resume_event(partition: 0))

      assert_equal({ "topic" => { 0 => 95, 1 => 95 } }, registry.fetch(client_name))
    end

    it "does not raise when the partition was not tracked" do
      refresher.on_client_resume(resume_event)
    end
  end

  context "when partitions are paused from many threads while the listener refreshes" do
    let(:workers) { 4 }
    let(:pauses_per_worker) { 5_000 }
    let(:controlled_clock) { false }
    # Structs instead of stubs, as Mocha does not support calls from many threads at once
    let(:subscription_group) { Struct.new(:id).new(sg_id) }
    let(:client) { Struct.new(:name).new(client_name) }

    it "does not raise and does not lose any pause" do
      # Read before the threads start: `let` is not thread safe in Minitest
      [refresher, client, subscription_group, pauses_per_worker]
      errors = Queue.new

      threads = Array.new(workers) do |worker|
        Thread.new do
          pauses_per_worker.times do |i|
            refresher.on_client_pause(pause_event(topic: "t#{worker}-#{i / 50}", partition: i % 50))
          rescue => e
            errors << e
          end
        end
      end

      listener = Thread.new do
        refresher.on_client_events_poll(tick_event) while threads.any?(&:alive?)
      end

      threads.each(&:join)
      listener.join

      assert_equal 0, errors.size

      # Lets all the pauses reach the pause age and the next refresh become due
      sleep(0.01)
      refresher.on_client_events_poll(tick_event)

      assert_equal workers * pauses_per_worker, registry.fetch(client_name).values.sum(&:size)
    end
  end

  context "when partitions are paused from many threads while the listener resumes others" do
    let(:workers) { 4 }
    let(:pauses_per_worker) { 5_000 }
    let(:controlled_clock) { false }
    # Structs instead of stubs, as Mocha does not support calls from many threads at once
    let(:subscription_group) { Struct.new(:id).new(sg_id) }
    let(:client) { Struct.new(:name).new(client_name) }

    it "does not raise and does not lose any pause that was not resumed" do
      # Read before the threads start: `let` is not thread safe in Minitest
      [refresher, client, subscription_group, pauses_per_worker]
      errors = Queue.new
      to_resume = Queue.new

      threads = Array.new(workers) do |worker|
        Thread.new do
          pauses_per_worker.times do |i|
            topic = "t#{worker}-#{i / 2}"
            partition = i % 2

            refresher.on_client_pause(pause_event(topic: topic, partition: partition))
            to_resume << topic if partition.zero?
          rescue => e
            errors << e
          end
        end
      end

      listener = Thread.new do
        while (topic = to_resume.pop)
          refresher.on_client_resume(resume_event(topic: topic, partition: 0))
        end
      end

      threads.each(&:join)
      to_resume << nil
      listener.join

      assert_equal 0, errors.size

      sleep(0.01)
      refresher.on_client_events_poll(tick_event)

      assert_equal workers * pauses_per_worker / 2, registry.fetch(client_name).values.sum(&:size)
    end
  end

  describe "#on_rebalance_partitions_revoked" do
    it "evicts stored data and stops tracking all pauses" do
      refresher.on_client_pause(pause_event)
      age_pause
      refresher.on_client_events_poll(tick_event)

      refute_nil registry.fetch(client_name)

      refresher.on_rebalance_partitions_revoked(revocation_event)

      assert_nil registry.fetch(client_name)

      # Without new pause events, nothing must be refreshed again even after aging
      age_pause
      refresher.on_client_events_poll(tick_event)

      assert_nil registry.fetch(client_name)
    end

    it "waits for a pause in progress on a worker thread" do
      revocation = nil
      revocation_status = nil

      # Read before the threads start: `let` is not thread safe in Minitest
      revocation_event
      revoke = -> { refresher.on_rebalance_partitions_revoked(revocation_event) }
      current_name = client_name

      # Runs within the pause tracking, so the revocation can start while the pause is in progress
      client.define_singleton_method(:name) do
        revocation = Thread.new(&revoke)
        100.times { revocation.stop? ? break : sleep(0.01) }
        revocation_status = revocation.status
        current_name
      end

      refresher.on_client_pause(pause_event)
      revocation.join

      assert_equal "sleep", revocation_status
    end

    it "does not raise when nothing was tracked for a given subscription group" do
      refresher.on_rebalance_partitions_revoked(revocation_event)
    end
  end
end
