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
  end

  # Runs the given CLI the way `bin/karafka` does: load the environment, then run the command.
  # A command that calls `exit` (e.g. OptionParser's own `-h`/`--help` handling) would otherwise
  # end the whole run instead of failing this test, so we turn it into a regular error.
  # @param running_cli [Class] CLI class we want to run
  def run_cli(running_cli = described_class)
    Karafka::Cli::Base.load
    running_cli.start
  rescue SystemExit => e
    raise "the CLI called exit(#{e.status}) instead of printing the command list"
  end

  describe "printing help without a boot file" do
    before do
      @original_boot_file = ENV["KARAFKA_BOOT_FILE"]
      @original_argv = ARGV.dup
      ENV["KARAFKA_BOOT_FILE"] = "/nonexistent/karafka.rb"
    end

    after do
      ENV["KARAFKA_BOOT_FILE"] = @original_boot_file
      ARGV.replace(@original_argv)
    end

    [
      ["for `karafka help`", %w[help]],
      ["for `karafka --help`", %w[--help]],
      ["for `karafka -h`", %w[-h]],
      ["for bare `karafka`", []],
      ["for `karafka help --help`", %w[help --help]],
      ["for `karafka help --bogus`", %w[help --bogus]],
      ["for `karafka help server`", %w[help server]],
      ["for `karafka --help server`", %w[--help server]]
    ].each do |label, argv|
      it "prints the command list #{label}" do
        ARGV.replace(argv)

        output, = capture_io { run_cli }

        assert_includes output, "Karafka commands:"
      end
    end

    it "still requires a boot file for the server command" do
      ARGV.replace(%w[server])

      assert_raises(Karafka::Errors::MissingBootFileError) { run_cli }
    end

    it "does not require a boot file for the install command" do
      ARGV.replace(%w[install])

      Karafka::Cli::Base.load
    end

    it "still fails for an unknown command" do
      ARGV.replace(%w[unknown])

      assert_raises(Karafka::Errors::MissingBootFileError) { run_cli }
    end
  end

  describe "when the running CLI has its own help command" do
    # We use a help command subclass here because a direct `Karafka::Cli::Base` subclass would
    # leak into the commands of the core CLI via the ObjectSpace lookup.
    before do
      @original_argv = ARGV.dup

      @help_command = Class.new(Karafka::Cli::Help) do
        class << self
          # @return [Array<Symbol>] names of the calls this command got
          def calls
            @calls ||= []
          end

          # A command takes its name from its class name. This class has none, so we give it the
          # name the CLI looks for.
          def name
            "help"
          end
        end

        def call
          self.class.calls << :call
        end
      end

      @custom_cli = Class.new(described_class) do
        class << self
          # @return [Class] the help command this CLI exposes
          attr_accessor :help_command

          private

          def commands
            [help_command]
          end
        end
      end

      @custom_cli.help_command = @help_command
    end

    after do
      ARGV.replace(@original_argv)
    end

    [%w[--help], %w[-h], %w[help], []].each do |argv|
      it "uses it for `karafka #{argv.join(" ")}`" do
        ARGV.replace(argv)
        calls = @help_command.calls.size

        capture_io { run_cli(@custom_cli) }

        assert_equal 1, @help_command.calls.size - calls
      end
    end
  end

  describe "when the running CLI has no help command of its own" do
    before do
      @original_argv = ARGV.dup
    end

    after do
      ARGV.replace(@original_argv)
    end

    it "falls back to the core help command" do
      ARGV.replace(%w[--help])

      custom_cli = Class.new(described_class) do
        class << self
          private

          def commands
            []
          end
        end
      end

      output, = capture_io { run_cli(custom_cli) }

      assert_includes output, "Karafka commands:"
    end
  end
end
