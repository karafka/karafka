# frozen_string_literal: true

describe_current do
  let(:base) { described_class.new }

  describe "#initialize" do
    it "freezes the instance for Ractor shareability" do
      assert_predicate base, :frozen?
    end
  end
end
