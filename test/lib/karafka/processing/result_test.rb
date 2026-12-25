# frozen_string_literal: true

describe_current do
  let(:result) { described_class.new }
  let(:cause) { StandardError.new }

  it { assert_predicate result, :success? }

  context "when we succeed" do
    before { result.success! }

    it { assert_predicate result, :success? }
    it { assert_same false, result.cause }
    it { assert_same true, result.success? }
    it { assert_same false, result.failure? }
  end

  context "when we fail" do
    before { result.failure!(cause) }

    it { refute_predicate result, :success? }
    it { assert_equal cause, result.cause }
    it { assert_same false, result.success? }
    it { assert_same true, result.failure? }
  end

  context "when we fail and succeed" do
    before do
      result.failure!(cause)
      result.success!
    end

    it { assert_predicate result, :success? }
    it { assert_same false, result.cause }
    it { assert_same true, result.success? }
    it { assert_same false, result.failure? }
  end
end
