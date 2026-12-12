# frozen_string_literal: true

describe_current do
  let(:swarm_cli) { described_class.new }
  let(:server_cli) { Karafka::Cli::Server.new }
  let(:supervisor) { Karafka::Swarm::Supervisor.new }

  it { assert_operator described_class, :<, Karafka::Cli::Base }

  describe "#call" do
    before do
      server_cli.class.stubs(:new).returns(server_cli)
      server_cli.stubs(:register_inclusions)
      server_cli.stubs(:register_exclusions)
      supervisor.class.stubs(:new).returns(supervisor)
      supervisor.stubs(:run)
      Karafka::Swarm.stubs(:supported?).returns(true)
    end

    context "when we run in foreground (not daemonized)" do
      it "expected to register inclusions and exclusions" do
        server_cli.expects(:register_inclusions)
        server_cli.expects(:register_exclusions)
        swarm_cli.call
      end

      it "expect to run supervisor" do
        supervisor.expects(:run)
        swarm_cli.call
      end
    end

    context "when forking is not supported" do
      before { Karafka::Swarm.stubs(:supported?).returns(false) }

      it "expect to raise not supported error" do
        assert_raises(Karafka::Errors::UnsupportedOptionError) { swarm_cli.call }
      end
    end
  end

  describe "#print_marketing_info" do
    it { swarm_cli.send(:print_marketing_info) }

    context "when in pro" do
      before { Karafka.stubs(:pro?).returns(true) }

      it { swarm_cli.send(:print_marketing_info) }
    end
  end

  describe "#names" do
    it { assert_equal %w[swarm].sort, swarm_cli.class.names.sort }
  end
end
