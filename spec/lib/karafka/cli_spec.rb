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

  describe "printing help without a boot file" do
    let(:original_boot_file) { ENV["KARAFKA_BOOT_FILE"] }

    before do
      # Read before we override it so `after` can restore the original value
      original_boot_file
      ENV["KARAFKA_BOOT_FILE"] = "/nonexistent-60892/karafka.rb"
    end

    after do
      ENV["KARAFKA_BOOT_FILE"] = original_boot_file
    end

    # Mirrors bin/karafka: load the environment, then run the command. A command that calls
    # `exit` (e.g. OptionParser's own `-h`/`--help` handling) would otherwise end the whole run
    # instead of failing this example, so we turn it into a regular error.
    def run_cli
      Karafka::Cli::Base.load
      cli.start
    rescue SystemExit => e
      raise "the CLI called exit(#{e.status}) instead of printing the command list"
    end

    [
      ["for `karafka help`", %w[help]],
      ["for `karafka --help`", %w[--help]],
      ["for `karafka -h`", %w[-h]],
      ["for bare `karafka`", []]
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
end
