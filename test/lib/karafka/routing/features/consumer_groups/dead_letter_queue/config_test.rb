# frozen_string_literal: true

describe_current do
  let(:config) do
    described_class.new(
      active: active,
      independent: independent,
      transactional: transactional
    )
  end

  let(:independent) { false }
  let(:active) { true }
  let(:transactional) { true }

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

  describe "#independent?" do
    context "when independent" do
      let(:independent) { true }

      it { assert_same true, config.independent? }
    end

    context "when not independent" do
      let(:independent) { false }

      it { assert_same false, config.independent? }
    end
  end

  describe "#transactional?" do
    context "when independent" do
      let(:transactional) { true }

      it { assert_same true, config.transactional? }
    end

    context "when not transactional" do
      let(:transactional) { false }

      it { assert_same false, config.transactional? }
    end
  end
end
