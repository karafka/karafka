# frozen_string_literal: true

describe_current do
  describe "class methods" do
    let(:base_cli_class) { described_class }

    describe "#name" do
      it { assert_equal "base", base_cli_class.name }
    end

    describe "#names" do
      it { assert_equal %w[base], base_cli_class.names }
    end

    describe "#load" do
      before do
        @original_argv = ARGV.dup
      end

      after do
        ARGV.replace(@original_argv)
      end

      # The bare command and the help forms print the command list without a boot file, so we
      # check a command that still requires one.
      it "expect to raise an error when the boot file is missing" do
        ARGV.replace(%w[server])

        assert_raises(Karafka::Errors::MissingBootFileError) { base_cli_class.load }
      end
    end
  end

  describe "#call" do
    let(:base_cli) { described_class.new }

    it { assert_raises(NotImplementedError) { base_cli.call } }
  end
end
