# frozen_string_literal: true

describe_current do
  let(:config) { described_class.new(active: active) }

  describe "#active?" do
    context "when active" do
      let(:active) { true }

      it { assert_same true, config.active? }
    end

    context "when not active" do
      let(:active) { false }

      it { assert_same false, config.active? }
    end
  end
end
