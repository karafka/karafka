# frozen_string_literal: true

describe_current do
  let(:listener) { described_class.new }

  let(:node) { build(:swarm_node_with_writer) }
  let(:pipe) { IO.pipe.last }
  let(:orphaned) { [false] }

  before do
    Karafka::App.config.swarm.node = node
    node.stubs(:orphaned?).returns(*orphaned)
  end

  after { Karafka::App.config.swarm.node = false }

  context "when events poll happens too often" do
    context "when node becomes orphaned" do
      let(:orphaned) { [false, true] }
      let(:exits) { [] }

      before do
        listener.on_client_events_poll(nil)
        Kernel.stubs(:exit!).with { |*args| exits << args }
      end

      it "expect to do nothing as too often" do
        listener.on_client_events_poll(nil)
        assert_empty exits
      end
    end
  end

  context "when events poll happens not too often" do
    let(:writes) { [] }

    before { node.stubs(:write).with { |*args| writes << args } }

    it "expect to write ok status to the node" do
      listener.on_client_events_poll(nil)
      assert_equal [["0"]], writes
    end

    context "when node becomes orphaned" do
      let(:orphaned) { [true] }
      let(:exits) { [] }

      before { Kernel.stubs(:exit!).with { |*args| exits << args } }

      it "expect to exit!" do
        listener.on_client_events_poll(nil)
        assert_equal [[3]], exits
      end
    end
  end

  describe "#on_connection_listener_before_fetch_loop" do
    let(:writes) { [] }

    before { node.stubs(:write).with { |*args| writes << args } }

    it "expect to report liveness" do
      listener.on_connection_listener_before_fetch_loop(nil)
      assert_equal [["0"]], writes
    end
  end
end
