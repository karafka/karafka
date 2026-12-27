# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new }

  let(:listener_class) { Karafka::Connection::ConsumerGroups::Listener }
  let(:listener_g11) { listener_class.new(subscription_group1, jobs_queue, scheduler) }
  let(:listener_g12) { listener_class.new(subscription_group1, jobs_queue, scheduler) }
  let(:subscription_group1) { build(:routing_subscription_group, topics: [routing_topic]) }
  let(:listener_g21) { listener_class.new(subscription_group2, jobs_queue, scheduler) }
  let(:listener_g22) { listener_class.new(subscription_group2, jobs_queue, scheduler) }
  let(:subscription_group2) { build(:routing_subscription_group, topics: [routing_topic]) }
  let(:listeners) { [listener_g11, listener_g12, listener_g21, listener_g22] }
  let(:routing_topic) { build(:routing_topic) }
  let(:status) { Karafka::Connection::Status.new }

  let(:jobs_queue) { Karafka::Processing::ConsumerGroups::JobsQueue.new }
  let(:scheduler) { Karafka::Processing::Schedulers::Default.new(jobs_queue) }
  let(:app) { Karafka::App }
  let(:calls) { Hash.new { |hash, name| hash[name] = [] } }

  before do
    listeners.each do |listener|
      listener.stubs(:start!).with { |*args| calls[:start!] << [listener, args] }

      # Keeps the real transition, so the listener state still changes
      stop = listener.method(:stop!)
      stops = calls[:stop!]
      listener.define_singleton_method(:stop!) do |*args|
        stops << [listener, args]
        stop.call(*args)
      end
    end
  end

  describe "#register" do
    it "expect to start all listeners" do
      manager.register(listeners)

      assert_equal(listeners, calls[:start!].map(&:first))
    end
  end

  describe "#done?" do
    before { manager.register(listeners) }

    context "when all listeners are done" do
      before { listeners.each(&:stopped!) }

      it { assert_same true, manager.done? }
    end

    context "when some listeners are not done" do
      it { assert_same false, manager.done? }
    end
  end

  describe "#control" do
    before { manager.register(listeners) }

    context "when under quiet" do
      before do
        app.stubs(done?: true, quieting?: true)
        app.stubs(:quieted!).with { |*args| calls[:quieted!] << args }.returns(true)
      end

      context "when it just started" do
        it "expect to switch listeners to quieting" do
          manager.control

          assert_same true, listeners.all?(&:quieting?)
        end
      end

      context "when not all listeners are quieted" do
        it "expect not to switch process to quiet" do
          manager.control

          assert_empty calls[:quieted!]
        end
      end

      context "when all listeners are quieted" do
        before do
          app.stubs(:quiet?).returns(true)

          manager.control
          listeners.each(&:quieted!)
          manager.control
        end

        it "expect to switch whole process to quieting" do
          refute_empty calls[:quieted!]
        end

        it "expect not to move them forward to stopping" do
          assert_empty calls[:stop!]
        end
      end
    end

    context "when under shutdown" do
      before { app.stubs(:done?).returns(true) }

      context "when shutdown is happening" do
        context "when it just started" do
          it "expect to switch listeners to quieting" do
            manager.control

            assert_same true, listeners.all?(&:quieting?)
          end
        end

        context "when we run control multiple times during quieting" do
          before { 10.times { manager.control } }

          it "expect not to change state from quieting" do
            assert_same true, listeners.all?(&:quieting?)
          end
        end

        context "when all listeners are quiet" do
          before do
            manager.control
            listeners.each { |listener| listener.stubs(:quiet?).returns(true) }
          end

          it "expect to request all of them to stop" do
            manager.control

            assert_same true, listeners.all?(&:stopping?)
          end
        end
      end
    end

    context "when not under shutdown" do
      it "expect to do nothing" do
        manager.control
        quieting = listeners.all?(&:quieting?)
        listeners

        assert_equal quieting, listeners.all?(&:quieting?)
      end
    end
  end
end
