# frozen_string_literal: true

describe_current do
  let(:cli) { described_class }

  describe ".commands" do
    let(:available_commands) do
      [
        Karafka::Cli::Console,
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

    describe "when a command fails with a validation error" do
      before do
        @original_argv = ARGV.dup
        ARGV.replace(["topics", "plan"])
      end

      after { ARGV.replace(@original_argv) }

      it "expect to print the message and exit with 1" do
        Karafka::Cli::Topics
          .stubs(:new)
          .raises(Karafka::Errors::CommandValidationError, "some reason")

        error = nil
        assert_output(/some reason/) do
          error = assert_raises(SystemExit) { cli.start }
        end

        assert_equal 1, error.status
      end

      it "expect to print nothing and exit with 1 when raised without a message" do
        Karafka::Cli::Topics.stubs(:new).raises(Karafka::Errors::CommandValidationError)

        error = nil
        output, = capture_io { error = assert_raises(SystemExit) { cli.start } }

        assert_equal "", output
        assert_equal 1, error.status
      end

      it "expect not to catch other errors" do
        Karafka::Cli::Topics.stubs(:new).raises(StandardError, "boom")

        assert_raises(StandardError) { cli.start }
      end
    end
  end
end
