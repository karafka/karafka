# frozen_string_literal: true

describe_current do
  let(:config) do
    described_class.new(
      active: active,
      key: key,
      headers: headers
    )
  end

  let(:active) { true }
  let(:key) { rand }
  let(:payload) { rand }
  let(:headers) { rand }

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
