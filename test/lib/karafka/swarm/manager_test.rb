# frozen_string_literal: true

describe_current do
  let(:manager) { described_class.new }

  let(:cfg) { Karafka::App.config }
  let(:swarm_cfg) { cfg.internal.swarm }
  let(:original_node_report_timeout) { swarm_cfg.node_report_timeout }
  let(:original_node_restart_timeout) { swarm_cfg.node_restart_timeout }
  let(:original_shutdown_timeout) { cfg.shutdown_timeout }
  let(:calls) { Hash.new { |hash, key| hash[key] = [] } }

  before do
    original_node_report_timeout
    original_node_restart_timeout
    original_shutdown_timeout

    Process.stubs(:fork).returns(Process.pid)
    manager.start
  end

  after do
    swarm_cfg.node_report_timeout = original_node_report_timeout
    swarm_cfg.node_restart_timeout = original_node_restart_timeout
    cfg.shutdown_timeout = original_shutdown_timeout
  end

  def track(*actions)
    manager.nodes.each do |node|
      actions.each do |action|
        node.stubs(action).with { |*args| calls[[node.id, action]] << args }
      end
    end
  end

  %i[
    quiet
    stop
    terminate
    cleanup
  ].each do |action|
    describe "##{action}" do
      before { track(action) }

      it "expect to #{action} each node" do
        manager.public_send(action)

        manager.nodes.each do |node|
          assert_equal [[]], calls[[node.id, action]]
        end
      end
    end
  end

  describe "#signal" do
    let(:signal) { rand.to_s }

    before { track(:signal) }

    it "expect to pass same to all nodes" do
      manager.signal(signal)

      manager.nodes.each do |node|
        assert_equal [[signal]], calls[[node.id, :signal]]
      end
    end
  end

  describe "#stopped?" do
    context "when even one is alive" do
      it { assert_same false, manager.stopped? }
    end

    context "when none alive" do
      before { manager.nodes.each { |node| node.stubs(:alive?).returns(false) } }

      it { assert_same true, manager.stopped? }
    end
  end

  describe "#restart_backoff" do
    let(:target_node) { manager.nodes.first }

    before do
      swarm_cfg.node_restart_timeout = 5_000

      manager.nodes.each do |node|
        node.stubs(:start)
        node.stubs(:cleanup)
        node.stubs(:status).returns(0)
      end
    end

    context "when all nodes are alive" do
      before { manager.control }

      it { assert_nil manager.restart_backoff }
    end

    context "when a node died and waits for a restart" do
      before do
        target_node.stubs(:alive?).returns(false)
        manager.control
      end

      it "expect to return the time left until its restart" do
        assert_operator manager.restart_backoff, :>=, 4_000
        assert_operator manager.restart_backoff, :<=, 5_000
      end
    end

    context "when a node died and its restart is overdue" do
      before do
        swarm_cfg.node_restart_timeout = 50
        target_node.stubs(:alive?).returns(false)
        manager.control
        sleep(0.1)
      end

      it { assert_equal 0, manager.restart_backoff }
    end

    context "when a dead node was restarted" do
      before do
        swarm_cfg.node_restart_timeout = 50
        target_node.stubs(:alive?).returns(false)
        manager.control
        sleep(0.1)
        manager.control
      end

      it { assert_nil manager.restart_backoff }
    end
  end

  describe "#control" do
    let(:target_node) { manager.nodes.first }

    context "when node is alive and healthy" do
      before { track(:stop, :terminate) }

      it "expect not to trigger any actions on it" do
        manager.control

        manager.nodes.each do |node|
          assert_empty calls[[node.id, :stop]]
          assert_empty calls[[node.id, :terminate]]
        end
      end
    end

    context "when node is alive but reported that is unhealthy" do
      before do
        target_node.stubs(:status).returns(1)
        track(:stop, :terminate)
      end

      it "expect to trigger stop on target node" do
        manager.control

        assert_equal 1, calls[[target_node.id, :stop]].size
      end

      it "expect not to trigger terminate on any node" do
        manager.control

        manager.nodes.each do |node|
          assert_empty calls[[node.id, :terminate]]
        end
      end

      it "expect not to trigger stop on other nodes" do
        manager.control

        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :stop]]
        end
      end
    end

    context "when node is not reporting any health for a short period of time" do
      before do
        target_node.stubs(:status).returns(-1)
        track(:stop, :terminate)
      end

      it "expect not to trigger stop or terminate on any nodes" do
        manager.control

        manager.nodes.each do |node|
          assert_empty calls[[node.id, :stop]]
          assert_empty calls[[node.id, :terminate]]
        end
      end
    end

    context "when node is not reporting any health for a long period of time" do
      before do
        original_node_report_timeout
        swarm_cfg.node_report_timeout = 100

        track(:stop, :terminate)
        manager.nodes.each { |node| node.stubs(:status).returns(0) }

        target_node.stubs(:status).returns(-1)

        10.times do
          manager.control
          sleep(0.02)
        end

        manager.control
      end

      after { swarm_cfg.node_report_timeout = original_node_report_timeout }

      it "expect to trigger stop on target node" do
        manager.control

        assert_equal 1, calls[[target_node.id, :stop]].size
      end

      it "expect not to trigger terminate on any node" do
        manager.control

        manager.nodes.each do |node|
          assert_empty calls[[node.id, :terminate]]
        end
      end

      it "expect not to trigger stop on other nodes" do
        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :stop]]
        end
      end
    end

    context "when node is alive but did not respond to stop request for a short time" do
      before do
        original_node_report_timeout
        swarm_cfg.node_report_timeout = 100

        track(:stop, :terminate)
        manager.nodes.each { |node| node.stubs(:status).returns(0) }

        target_node.stubs(:status).returns(-1)

        10.times do
          manager.control
          sleep(0.02)
        end

        manager.control
        sleep(0.02)
        manager.control
      end

      it "expect to trigger stop on target node except the first one" do
        manager.control

        assert_equal 1, calls[[target_node.id, :stop]].size
      end

      it "expect not to trigger terminate on any node" do
        manager.control

        manager.nodes.each do |node|
          assert_empty calls[[node.id, :terminate]]
        end
      end

      it "expect not to trigger stop on other nodes" do
        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :stop]]
        end
      end
    end

    context "when node is alive but did not respond to stop request for a long time" do
      before do
        swarm_cfg.node_report_timeout = 100
        cfg.shutdown_timeout = 50

        track(:stop, :terminate)
        manager.nodes.each { |node| node.stubs(:status).returns(0) }

        target_node.stubs(:status).returns(-1)

        10.times do
          manager.control
          sleep(0.02)
        end

        manager.control
        sleep(0.1)
        manager.control
      end

      it "expect to trigger stop on target node except the first one" do
        manager.control

        assert_equal 1, calls[[target_node.id, :stop]].size
        assert_equal 1, calls[[target_node.id, :terminate]].size
      end

      it "expect not to trigger terminate on other nodes" do
        manager.control

        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :terminate]]
        end
      end

      it "expect not to trigger stop on other nodes" do
        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :stop]]
        end
      end
    end

    context "when node has been stopped and it is still in a zombie mode" do
      before do
        track(:start, :stop, :terminate, :cleanup)
        manager.nodes.each { |node| node.stubs(:status).returns(0) }

        target_node.stubs(:alive?).returns(false)

        manager.control
        manager.control
      end

      it "expect to collect state and not restart" do
        assert_equal 1, calls[[target_node.id, :cleanup]].size
      end

      it "expect not to start it yet" do
        assert_empty calls[[target_node.id, :start]]
      end

      it "expect not to clean other nodes" do
        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :cleanup]]
        end
      end
    end

    context "when node has been stopped and it is time to restart it" do
      before do
        swarm_cfg.node_restart_timeout = 50

        track(:start, :stop, :terminate, :cleanup)
        manager.nodes.each { |node| node.stubs(:status).returns(0) }

        target_node.stubs(:alive?).returns(false)

        manager.control
        sleep(0.1)
        manager.control
      end

      it "expect to collect state and not restart" do
        assert_equal 1, calls[[target_node.id, :cleanup]].size
      end

      it "expect to start it" do
        assert_equal 1, calls[[target_node.id, :start]].size
      end

      it "expect not to clean or start other nodes" do
        manager.nodes.each do |node|
          next if node == target_node

          assert_empty calls[[node.id, :cleanup]]
          assert_empty calls[[node.id, :start]]
        end
      end
    end
  end
end
