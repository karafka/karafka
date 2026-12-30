# frozen_string_literal: true

describe_current do
  let(:console_cli) { described_class.new }

  it { assert_operator described_class, :<, Karafka::Cli::Base }

  let(:info) { Karafka::Cli::Info.new }

  before { info.class.stubs(:new).returns(info) }

  describe "#call" do
    context "when running without rails" do
      before do
        Gem.stubs(:bin_path).with("irb", "irb").returns("/bin/irb")
        info.stubs(:call)
        console_cli.stubs(:exec)
      end

      it "expect to execute irb with boot file required" do
        info.expects(:call)
        console_cli.expects(:exec).with(
          {
            "KARAFKA_CONSOLE" => "true",
            "IRBRC" => "#{Karafka.gem_root}/.console_irbrc"
          },
          "bundle",
          "exec",
          "irb",
          "-r",
          Karafka.boot_file.to_s
        )
        console_cli.call
      end

      context "when irb is not in the bundle" do
        before do
          Gem
            .stubs(:bin_path)
            .with("irb", "irb")
            .raises(Gem::Exception, "can't find executable irb for gem irb")
        end

        it "expect to explain how to add irb and exit with an error" do
          info.expects(:call).never
          console_cli.expects(:exec).never

          error = nil
          assert_output(/Add `gem "irb"` to your Gemfile/) do
            error = assert_raises(SystemExit) { console_cli.call }
          end

          assert_equal 1, error.status
        end
      end

      context "when irb gem is not installed" do
        before do
          Gem
            .stubs(:bin_path)
            .with("irb", "irb")
            .raises(Gem::GemNotFoundException, "can't find gem irb")
        end

        it "expect to exit with an error" do
          info.expects(:call).never
          console_cli.expects(:exec).never

          error = nil
          assert_output(/needs the irb gem/) do
            error = assert_raises(SystemExit) { console_cli.call }
          end

          assert_equal 1, error.status
        end
      end
    end

    context "when running with rails" do
      before do
        Karafka.stubs(:rails?).returns(true)
        Gem.stubs(:bin_path)
        info.stubs(:call)
        console_cli.stubs(:exec)
      end

      it "expect to execute rails console" do
        info.expects(:call)
        console_cli.expects(:exec).with(
          { "KARAFKA_CONSOLE" => "true" },
          "bundle",
          "exec",
          "rails",
          "console"
        )
        console_cli.call
      end

      it "expect not to check for irb" do
        Gem.expects(:bin_path).never
        console_cli.call
      end
    end
  end

  describe "#names" do
    it { assert_equal %w[c console], console_cli.class.names }
  end
end
