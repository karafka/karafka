# frozen_string_literal: true

RSpec.describe_current do
  subject(:contract) { described_class.new }

  let(:result) { contract.call({ topic_names: topic_names }) }

  context "when all the names are strings without null bytes" do
    let(:topic_names) { %w[billing zażółć] }

    it { expect(result).to be_success }
  end

  context "when a name is a Symbol" do
    let(:topic_names) { [:billing] }

    it { expect(result).to be_success }
  end

  context "when there are no names" do
    let(:topic_names) { [] }

    it { expect(result).to be_success }
  end

  context "when a name has a null byte" do
    let(:topic_names) { ["billing", "billing\0x"] }

    it { expect(result).not_to be_success }
    it { expect(result.errors).to eq({ topic_names: "needs to be an array of names without null bytes" }) }
  end

  context "when the names are not an array" do
    let(:topic_names) { "billing" }

    it { expect(result).not_to be_success }
  end

  context "when the key is missing" do
    let(:result) { contract.call({}) }

    it { expect(result).not_to be_success }
  end
end
