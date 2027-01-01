# frozen_string_literal: true

describe_current do
  let(:immediate) { described_class.instance }

  describe ".instance" do
    it "returns a singleton instance" do
      instance1 = described_class.instance
      instance2 = described_class.instance
      assert_same instance2, instance1
    end
  end

  describe "#retrieve" do
    it "does nothing and returns nil" do
      assert_nil immediate.retrieve
    end

    it "can be called multiple times safely" do
      assert_equal [nil] * 3, Array.new(3) { immediate.retrieve }
    end
  end
end
