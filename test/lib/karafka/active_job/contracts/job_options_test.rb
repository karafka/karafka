# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:config) do
    {
      dispatch_method: :produce_sync
    }
  end

  context "when config is valid" do
    it { assert_predicate contract.call(config), :success? }
  end

  context "when there is no dispath method" do
    before { config.delete(:dispatch_method) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when dispatch method is not valid" do
    before { config[:dispatch_method] = rand.to_s }

    it { refute_predicate contract.call(config), :success? }
  end

  context "when there is no dispath many method" do
    before { config.delete(:dispatch_many_method) }

    it { assert_predicate contract.call(config), :success? }
  end

  context "when dispatch many method is not valid" do
    before { config[:dispatch_many_method] = rand.to_s }

    it { refute_predicate contract.call(config), :success? }
  end
end
