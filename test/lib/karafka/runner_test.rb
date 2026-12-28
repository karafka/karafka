# frozen_string_literal: true

describe_current do
  let(:runner) { described_class.new }

  describe "#call" do
    let(:status) { Karafka::App.config.internal.status }
    let(:manager) { Karafka::App.config.internal.connection.manager }
    let(:original_jobs_queue) { Karafka::Server.jobs_queue }
    let(:original_workers) { Karafka::Server.workers }
    let(:original_listeners) { Karafka::Server.listeners }

    before do
      original_jobs_queue
      original_workers
      original_listeners

      Karafka::Server.jobs_queue = Karafka::App.config.internal.processing.jobs_queue_class.new
      Karafka::Server.workers = Karafka::Processing::WorkersPool.new
      # Stub scale so no real worker threads are started in specs. Without this, scale(N)
      # spawns threads that block on jobs_queue.pop and never stop.
      Karafka::Server.workers.stubs(:scale)
      Karafka::Server.workers.stubs(:join)
    end

    after do
      Karafka::Server.jobs_queue = original_jobs_queue
      Karafka::Server.workers = original_workers
      Karafka::Server.listeners = original_listeners
      manager.register([])
      status.reset!
      status.initialized!
    end

    let(:subscription_group) { create(:routing_subscription_group) }

    context "when everything is ok" do
      let(:listeners) { [listener] }
      let(:listener) do
        stub(
          start!: nil,
          stopped?: false,
          quiet!: true,
          quiet?: true,
          stop!: true,
          subscription_group: subscription_group
        ).responds_like_instance_of(Karafka::Connection::ConsumerGroups::Listener)
      end

      before do
        Karafka::App.config.internal.connection.conductor.stubs(:wait)
        manager.stubs(:done?).returns(true)
        Karafka::Connection::ListenersBatch.stubs(:new).returns(listeners)
        Karafka::App.stubs(:done?).returns(true)
      end

      it "starts asynchronously consumption for each listener" do
        runner.call

        assert_same listeners, Karafka::Server.listeners
      end
    end

    context "when something goes wrong internaly" do
      let(:error) { StandardError }
      let(:stops) { [] }
      let(:errors) { [] }

      before do
        Karafka::Connection::ListenersBatch.stubs(:new).raises(error)
        Karafka::App.stubs(:stop!).with { |*args| stops << args }
        Karafka.monitor.subscribe("error.occurred") { |event| errors << event.payload }
      end

      it "stops the app and reraise" do
        raised = assert_raises(error) { runner.call }

        assert_equal [{ caller: runner, error: raised, type: "runner.call.error" }], errors
        assert_equal [[]], stops
      end
    end
  end
end
