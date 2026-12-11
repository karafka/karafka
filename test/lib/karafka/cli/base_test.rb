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
      it { assert_raises(Karafka::Errors::MissingBootFileError) { base_cli_class.load } }
    end
  end

  describe "#call" do
    let(:base_cli) { described_class.new }

    it { assert_raises(NotImplementedError) { base_cli.call } }
  end
end
