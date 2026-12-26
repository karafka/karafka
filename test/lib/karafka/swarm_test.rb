# frozen_string_literal: true

describe_current do
  let(:swarm) { described_class }

  context "when supported" do
    before { described_class.stubs(:supported?).returns(true) }

    it "expect not to raise that unsupported" do
      swarm.ensure_supported!
    end
  end

  context "when not supported" do
    before { Process.stubs(:respond_to?).with(:fork).returns(false) }

    it "expect to raise that unsupported" do
      error = assert_raises(Karafka::Errors::UnsupportedOptionError) { swarm.ensure_supported! }
      assert_equal RUBY_ENGINE, error.message
    end
  end

  it { swarm.supported? }
end
