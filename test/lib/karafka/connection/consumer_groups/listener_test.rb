# frozen_string_literal: true

describe_current do
  let(:listener) do
    described_class.new(
      subscription_group,
      jobs_queue,
      scheduler
    )
  end

  let(:subscription_group) { build(:routing_subscription_group, topics: [routing_topic]) }
  let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:scheduler) { Karafka::Processing::Schedulers::Default.new(jobs_queue) }
  let(:client) { Karafka::Connection::ConsumerGroups::Client.new(subscription_group, -> { true }) }
  let(:routing_topic) { build(:routing_topic) }
  let(:status) { Karafka::Connection::Status.new }
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  before do
    status.class.stubs(:new).returns(status)
    client.class.stubs(:new).returns(client)

    client.stubs(
      assignment: [],
      batch_poll: [],
      ping: nil
    )

    status.stubs(:running?).returns(true, false)
    status.stubs(:quiet?).returns(true, false)
  end

  after { client.stop }

  context "when all goes well" do
    before do
      client.stubs(:commit_offsets)
      listener.call
    end

    it "expect to run proper instrumentation" do
      Karafka.monitor.subscribe("connection.listener.before_fetch_loop") do |event|
        assert_equal subscription_group, event.payload[:subscription_group]
        assert_equal subscription_group, event.payload[:client]
        assert_equal listener, event.payload[:caller]
      end
    end
  end

  context "when we have lost partitions during rebalance and actions need to be taken" do
    let(:revoked_partitions) { { routing_topic.name => [2] } }
    let(:scheduled) do
      { consumption: [], revocation: [] }
    end
    # The messages buffer remap needs the topics collection, not a plain array
    let(:subscription_group) do
      build(:routing_subscription_group, topics: Karafka::Routing::Topics.new([routing_topic]))
    end

    before do
      client.stubs(:commit_offsets)

      # The first poll owns the partition, the second one reports it taken away without a revoke
      client
        .rebalance_manager
        .stubs(:revoked_partitions)
        .returns({}, revoked_partitions)

      raw_buffer = Karafka::Connection::RawMessagesBuffer.new
      raw_buffer << build(:kafka_fetched_message, topic: routing_topic.name, partition: 2, offset: 5)
      client.stubs(:batch_poll).returns(raw_buffer, Karafka::Connection::RawMessagesBuffer.new)

      # This spec has no workers, so the scheduler only records the jobs. Enqueued jobs would
      # never finish and the listener would wait for them forever.
      recorded = scheduled

      scheduled.each_key do |kind|
        scheduler.define_singleton_method(:"on_schedule_#{kind}") do |jobs|
          recorded[kind].concat(jobs)
        end
      end

      status.stubs(:running?).returns(true, true, false)

      listener.call
    end

    it "expect to schedule a revoked job for the partition taken away" do
      assert_equal 1, scheduled[:revocation].size

      coordinator = scheduled[:revocation].first.executor.coordinator

      assert_equal routing_topic.name, coordinator.topic.name
      assert_equal 2, coordinator.partition
    end
  end

  context "when there is a serious exception" do
    let(:error) { Exception }

    before do
      client.stubs(:batch_poll).raises(error)
      jobs_queue.stubs(:wait).with { |*args| calls[:wait] << args }
      jobs_queue.stubs(:clear).with { |*args| calls[:clear] << args }
      client.stubs(:reset).with { |*args| calls[:reset] << args }
      listener.stubs(:sleep)
      listener.call
    end

    it "expect to run proper instrumentation" do
      Karafka.monitor.subscribe("error.occurred") do |event|
        assert_equal listener, event.payload[:caller]
        assert_equal error, event.payload[:error]
        assert_equal "connection.listener.fetch_loop.error", event.payload[:type]
      end
    end

    it "expect to wait on the jobs queue" do
      assert_includes calls[:wait], [subscription_group.id]
    end

    it "expect to clear the jobs queue from any jobs from this subscription group" do
      assert_includes calls[:clear], [subscription_group.id]
    end

    it "expect to reset the client" do
      refute_empty calls[:reset]
    end
  end

  context "when the fetch loop fails and the listener keeps running" do
    let(:connection_config) { Karafka::App.config.internal.connection }
    let(:original_reset_backoff) { connection_config.reset_backoff }
    let(:clock) { [0] }
    let(:sleeps) { [] }
    let(:polls) { [] }

    before do
      original_reset_backoff
      connection_config.reset_backoff = 1_000

      client
        .stubs(:batch_poll)
        .with { |*args| polls << args }
        .raises(StandardError)
        .then
        .returns([])
      # Mocha uses the newest matching stub, so `running?` is true until the second poll
      status.stubs(:running?).returns(false)
      status.stubs(:running?).with { polls.size < 2 }.returns(true)
      client.stubs(:commit_offsets)
      client.stubs(:reset)

      clock_now = clock
      listener_sleeps = sleeps
      listener.define_singleton_method(:monotonic_now) { clock_now.first }
      listener.define_singleton_method(:sleep) do |time|
        listener_sleeps << time
        clock_now[0] += time * 1_000
      end

      listener.call
    end

    after { connection_config.reset_backoff = original_reset_backoff }

    it "expect to wait the whole reset backoff in short steps before retrying" do
      assert_equal 10, sleeps.count(0.1)
      assert_equal 2, polls.size
    end
  end

  context "when the listener stops during the reset backoff" do
    let(:sleeps) { [] }

    before do
      client.stubs(:batch_poll).with { |*args| calls[:batch_poll] << args }.raises(StandardError)

      events_poll = client.method(:events_poll)
      events_polls = calls[:events_poll]
      client.define_singleton_method(:events_poll) do |*args, **kwargs|
        events_polls << [args, kwargs]
        events_poll.call(*args, **kwargs)
      end

      client.stubs(:reset)
      status.stubs(:running?).returns(false)
      status.stubs(:running?).with { sleeps.size < 3 }.returns(true)
      listener.stubs(:sleep).with { |time| sleeps << time }

      listener.call
    end

    it "expect to end the backoff early" do
      assert_equal [0.1] * 3, sleeps.first(3)
      assert_equal 4, sleeps.size
    end

    it "expect to stop without retrying and without using the reset client again" do
      assert_equal 1, calls[:batch_poll].size
      assert_equal 1, calls[:events_poll].size
      assert_same true, listener.stopped?
    end
  end

  describe "#start!" do
    before do
      listener.stubs(:stopped?).returns(stopped)
      client.stubs(:reset).with { |*args| calls[:reset] << args }
      status.stubs(:reset!).with { |*args| calls[:reset!] << args }
      status.stubs(:start!).with { |*args| calls[:start!] << args }
      listener.stubs(:async_call).with { |*args| calls[:async_call] << args }

      listener.start!
    end

    context "when listener was stopped" do
      let(:stopped) { true }

      it "expect to reset client and status before running in async again" do
        refute_empty calls[:reset]
        refute_empty calls[:reset!]
        refute_empty calls[:start!]
        refute_empty calls[:async_call]
      end
    end

    context "when listener was not stopped" do
      let(:stopped) { false }

      it "expect not to reset and run async" do
        assert_empty calls[:reset]
        assert_empty calls[:reset!]
        refute_empty calls[:start!]
        refute_empty calls[:async_call]
      end
    end
  end
end
