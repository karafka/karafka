# frozen_string_literal: true

describe_current do
  let(:contract) { described_class.new }

  let(:result) { contract.call({ topic_names: topic_names }) }

  context "when all the names are strings without null bytes" do
    let(:topic_names) { %w[billing zażółć] }

    it { assert_predicate result, :success? }
  end

  context "when a name is a Symbol" do
    let(:topic_names) { [:billing] }

    it { assert_predicate result, :success? }
  end

  context "when there are no names" do
    let(:topic_names) { [] }

    it { assert_predicate result, :success? }
  end

  context "when a name has a null byte" do
    let(:topic_names) { ["billing", "billing\0x"] }

    it { refute_predicate result, :success? }
    it { assert_equal({ topic_names: "must be an array of names without null bytes" }, result.errors) }
  end

  context "when the names are not an array" do
    let(:topic_names) { "billing" }

    it { refute_predicate result, :success? }
  end

  context "when the key is missing" do
    let(:result) { contract.call({}) }

    it { refute_predicate result, :success? }
  end
end
