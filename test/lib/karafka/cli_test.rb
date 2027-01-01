# frozen_string_literal: true

describe_current do
  let(:cli) { described_class }

  describe ".commands" do
    let(:available_commands) do
      [
        Karafka::Cli::Console,
        Karafka::Cli::Groups,
        Karafka::Cli::Info,
        Karafka::Cli::Install,
        Karafka::Cli::Server,
        Karafka::Cli::Topics,
        Karafka::Cli::Help,
        Karafka::Cli::Swarm
      ].map(&:to_s).sort
    end

    it "expect to return all cli commands classes" do
      assert_equal available_commands, cli.send(:commands).map(&:to_s).sort
    end
  end

  describe ".start" do
    it "expect to use help when no command provided" do
      output, = capture_io { cli.start }

      assert_includes output, "Karafka commands:"
    end
  end
end
