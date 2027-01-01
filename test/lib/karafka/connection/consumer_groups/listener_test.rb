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
  let(:batch_poll_stubbed) { true }

  before do
    status.class.stubs(:new).returns(status)
    client.class.stubs(:new).returns(client)

    client.stubs(
      assignment: [],
      ping: nil
    )
    client.stubs(batch_poll: []) if batch_poll_stubbed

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

    before do
      client.stubs(:commit_offsets)

      client
        .rebalance_manager
        .stubs(:revoked_partitions)
        .returns(revoked_partitions)

      listener.call

      # Giving enough time to consume the job
      sleep(0.5)
    end

    it "expect the revoke job to be consumed meanwhile" do
      assert_equal({ busy: 0, enqueued: 0 }, jobs_queue.statistics)
    end
  end

  context "when a partition lost without a revoke comes back at a higher offset" do
    let(:batch_poll_stubbed) { false }
    let(:subscription_group) do
      build(:routing_subscription_group, topics: Karafka::Routing::Topics.new([routing_topic]))
    end
    let(:callback) do
      Karafka::Instrumentation::Callbacks::ConsumerGroups::Rebalance.new(
        subscription_group,
        client.id
      )
    end
    let(:consumed) { [] }
    let(:revoked) { [] }
    let(:pauses) { [] }

    def assign(partitions)
      list = Rdkafka::Consumer::TopicPartitionList.new
      list.add_topic(routing_topic.name, partitions)
      callback.on_partitions_assign(list)
      callback.on_partitions_assigned(list)
    end

    def batch(offsets = {})
      buffer = Karafka::Connection::RawMessagesBuffer.new

      offsets.each do |partition, offset|
        buffer << build(
          :kafka_fetched_message,
          topic: routing_topic.name,
          partition: partition,
          offset: offset
        )
      end

      buffer
    end

    before do
      Karafka.monitor.subscribe(Karafka::Instrumentation::AssignmentsTracker.instance)

      offsets = consumed
      revocations = revoked

      routing_topic.consumer = Class.new(Karafka::BaseConsumer) do
        define_method(:consume) do
          offsets << messages.first.offset
          raise StandardError if messages.first.offset == 20
        end

        define_method(:revoked) { revocations << partition }
      end

      client.stubs(commit_offsets: true, mark_as_consumed: true, resume: nil)
      client.stubs(:pause).with { |*args| pauses << args }

      polls = [
        lambda {
          assign([1, 2])
          batch(1 => 3, 2 => 5)
        },
        lambda {
          assign([1])
          batch
        },
        lambda {
          assign([1, 2])
          batch(2 => 20)
        }
      ]

      client.define_singleton_method(:batch_poll) do
        rebalance_manager.clear
        polls.shift.call
      end

      # There are no workers here, so the jobs run as soon as they are scheduled
      %w[consumption revocation shutdown].each do |type|
        scheduler.define_singleton_method(:"on_schedule_#{type}") do |jobs|
          jobs.each do |job|
            job.before_call
            job.call
            job.after_call
          end
        end
      end

      status.stubs(:running?).returns(true, true, true, false)

      listener.call
    end

    after { Karafka::Instrumentation::AssignmentsTracker.instance.clear }

    it "expect to retry the failed batch from its offset, not from the previously marked one" do
      assert_equal [3, 5, 20], consumed
      assert_equal [[routing_topic.name, 2, 20]], pauses.uniq.map { |args| args.first(3) }
    end

    it "expect to run #revoked also for the partition that was kept" do
      assert_equal [1, 2], revoked
    end
  end

  context "when there is a serious exception" do
    let(:error) { Exception }

    before do
      client.stubs(:batch_poll).raises(error)
      jobs_queue.stubs(:wait).with { |*args| calls[:wait] << args }
      jobs_queue.stubs(:clear).with { |*args| calls[:clear] << args }
      client.stubs(:reset).with do |*args|
        calls[:reset_order] << :client
        calls[:reset] << args
      end
      Karafka::Processing::ConsumerGroups::CoordinatorsBuffer
        .any_instance.stubs(:reset).with { calls[:reset_order] << :coordinators }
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

    it "expect to reset coordinators before the client" do
      assert_equal %i[coordinators client], calls[:reset_order].first(2)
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
