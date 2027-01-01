# frozen_string_literal: true

describe_current do
  let(:proxy) { described_class.new(raw_payload: payload) }

  let(:payload) { "test payload" }

  describe "#raw_payload" do
    it "returns the raw payload" do
      assert_equal payload, proxy.raw_payload
    end
  end

  describe "immutability" do
    it "is frozen" do
      assert_predicate proxy, :frozen?
    end
  end
end
