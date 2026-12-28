# frozen_string_literal: true

RSpec.describe_current do
  subject(:cli) { described_class }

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
      expect(cli.send(:commands).map(&:to_s).sort).to eq available_commands
    end
  end

  describe ".start" do
    it "expect to use help when no command provided" do
      expect { cli.start }.not_to raise_error
    end
  end

  # Runs the given CLI the way `bin/karafka` does: load the environment, then run the command.
  # A command that calls `exit` (e.g. OptionParser's own `-h`/`--help` handling) would otherwise
  # end the whole run instead of failing this example, so we turn it into a regular error.
  # @param running_cli [Class] CLI class we want to run
  def run_cli(running_cli = described_class)
    Karafka::Cli::Base.load
    running_cli.start
  rescue SystemExit => e
    raise "the CLI called exit(#{e.status}) instead of printing the command list"
  end

  describe "printing help without a boot file" do
    let(:original_boot_file) { ENV["KARAFKA_BOOT_FILE"] }

    before do
      # Read before we override it so `after` can restore the original value
      original_boot_file
      ENV["KARAFKA_BOOT_FILE"] = "/nonexistent/karafka.rb"
    end

    after do
      ENV["KARAFKA_BOOT_FILE"] = original_boot_file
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
        stub_const("ARGV", argv)

        expect { run_cli }.to output(/Karafka commands:/).to_stdout
      end
    end

    it "still requires a boot file for the server command" do
      stub_const("ARGV", %w[server])

      expect { run_cli }.to raise_error(Karafka::Errors::MissingBootFileError)
    end

    it "does not require a boot file for the install command" do
      stub_const("ARGV", %w[install])

      expect { Karafka::Cli::Base.load }.not_to raise_error
    end

    it "still fails for an unknown command" do
      stub_const("ARGV", %w[unknown])

      expect { run_cli }.to raise_error(Karafka::Errors::MissingBootFileError)
    end
  end

  describe "when the running CLI has its own help command" do
    # CLI subclasses can define their own help command, like it is the case with karafka-web.
    # We use a help command subclass here because a direct `Karafka::Cli::Base` subclass would
    # leak into the commands of the core CLI via the ObjectSpace lookup.
    let(:help_command) do
      Class.new(Karafka::Cli::Help) do
        # @return [Array<Symbol>] names of the calls this command got
        def self.calls
          @calls ||= []
        end

        def call
          self.class.calls << :call
        end
      end
    end

    before do
      stub_const(
        "CustomCli",
        Class.new(described_class) do
          class << self
            private

            def commands
              [CustomCli::Help]
            end
          end
        end
      )

      stub_const("CustomCli::Help", help_command)
    end

    [%w[--help], %w[-h], %w[help], []].each do |argv|
      it "uses it for `karafka #{argv.join(" ")}`" do
        stub_const("ARGV", argv)

        expect { run_cli(CustomCli) }.to change { help_command.calls.size }.by(1)
      end
    end
  end
end
