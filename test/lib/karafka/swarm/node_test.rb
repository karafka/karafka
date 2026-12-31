# frozen_string_literal: true

describe_current do
  let(:node) { build(:swarm_node_with_reader_and_writer) }

  describe "#status and #healthy" do
    context "when nothing to read" do
      it { assert_equal(-1, node.status) }
      it { assert_same true, node.healthy }
    end

    context "when healthy reported" do
      before do
        node.healthy
        # Wait as its async
        sleep(0.1)
      end

      it { assert_equal 0, node.status }
    end

    context "when unhealthy reported" do
      before do
        node.unhealthy
        # Wait as its async
        sleep(0.1)
      end

      it { assert_equal 1, node.status }
    end

    context "when pipe for writing is closed" do
      before { node.instance_variable_get(:@writer).close }

      it { assert_same false, node.healthy }
    end

    context "when pipe for reading is closed" do
      before { node.instance_variable_get(:@reader).close }

      it { assert_equal(-1, node.status) }
    end
  end

  describe "#orphaned?" do
    let(:node) { described_class.new(0, Process.ppid) }

    it { assert_same false, node.orphaned? }
  end

  describe "#stop" do
    it "expect to TERM for stop" do
      node.expects(:signal).with("TERM")
      node.stop
    end
  end

  describe "#terminate" do
    it "expect to KILL for terminate" do
      node.expects(:signal).with("KILL")
      node.terminate
    end
  end

  describe "#quiet" do
    it "expect to TSTP for quiet" do
      node.expects(:signal).with("TSTP")
      node.quiet
    end
  end

  describe "#signal" do
    let(:signal_string) { "TERM" }
    let(:kills) { [] }

    before do
      node.instance_variable_set(:@pid, Process.pid)
      Process.stubs(:kill).with { |*args| kills << args }
    end

    it "expect to send signal using Process.kill" do
      assert_same true, node.signal(signal_string)
      assert_equal [[signal_string, Process.pid]], kills
    end

    context "when process does not exist" do
      before do
        Process.stubs(:kill).raises(Errno::ESRCH)
      end

      it "returns false" do
        assert_same false, node.signal(signal_string)
      end
    end

    context "when node is known to be dead" do
      before do
        # Reproduce the real reap that caches @alive as false, rather than setting the ivar
        Process.stubs(:waitpid).raises(Errno::ECHILD)
        node.cleanup
      end

      it "returns false without signaling" do
        assert_same false, node.signal(signal_string)
        assert_empty kills
      end
    end
  end

  describe "#alive?" do
    # Fake fork with parent pid reference
    before do
      Process.stubs(:fork).returns(fork_pid)
      node.start
    end

    context "when node is alive" do
      let(:fork_pid) { Process.pid }

      it { assert_same true, node.alive? }
    end

    context "when node process is dead" do
      let(:fork_pid) do
        pid = fork { nil }
        sleep(0.5)
        pid
      end

      it { assert_same false, node.alive? }
    end
  end

  describe "#start and #cleanup" do
    # The forked node runs until killed, so it must not outlive the test
    after do
      node.terminate
      Process.wait(node.pid)
    rescue Errno::ECHILD
      nil
    end

    context "when we want to start node without stubs" do
      it "expect to start it" do
        node.start
        sleep(0.5)
        assert_same true, node.alive?
      end

      it "expect to be able to cleanup even if cleanup multiple times" do
        node.start
        sleep(0.5)
        node.cleanup
        node.cleanup
      end
    end

    context "when evaluating the start flow" do
      before do
        node.stubs(:fork).returns(Process.pid).yields
        Karafka::Server.stubs(:run)
      end

      it { node.start }
    end
  end
end
