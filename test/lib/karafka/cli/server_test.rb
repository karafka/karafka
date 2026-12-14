# frozen_string_literal: true

describe_current do
  let(:server_cli) { described_class.new }

  it { assert_operator described_class, :<, Karafka::Cli::Base }

  describe "#call" do
    before { Karafka::Server.stubs(:run) }

    context "when we run in foreground (not daemonized)" do
      it "expect not to daemonize anything" do
        server_cli.expects(:daemonize).never
        server_cli.call
      end
    end
  end

  describe "#print_marketing_info" do
    it { server_cli.send(:print_marketing_info) }

    context "when in pro" do
      before { Karafka.stubs(:pro?).returns(true) }

      it { server_cli.send(:print_marketing_info) }
    end
  end

  describe "#names" do
    it { assert_equal %w[s server consumer].sort, server_cli.class.names.sort }
  end
end
