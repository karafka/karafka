# frozen_string_literal: true

RSpec.describe_current do
  subject(:contract) { described_class.new }

  let(:result) { contract.call({ group_ids: group_ids }) }
  let(:utf8_result) { contract.call({ group_ids: group_ids, utf8: true }) }

  context "when all the ids are UTF-8 strings" do
    let(:group_ids) { %w[billing zażółć] }

    it { expect(result).to be_success }
    it { expect(utf8_result).to be_success }
  end

  context "when a UTF-8 id is tagged as BINARY" do
    let(:group_ids) { ["zażółć".b] }

    it { expect(result).to be_success }
    it { expect(utf8_result).to be_success }
  end

  context "when an id has bytes that are not valid UTF-8" do
    let(:group_ids) { ["billing", "zażółć".encode("ISO-8859-2")] }

    it { expect(result).to be_success }
    it { expect(utf8_result).not_to be_success }

    it do
      expect(utf8_result.errors)
        .to eq({ group_ids: "needs to be an array of strings with valid UTF-8 bytes" })
    end
  end

  context "when an id has a null byte" do
    let(:group_ids) { ["billing", "billing\0x"] }

    it { expect(result).not_to be_success }
    it { expect(utf8_result).not_to be_success }
    it { expect(result.errors).to eq({ group_ids: "needs to be an array of ids without null bytes" }) }
  end

  context "when an id is encoded as UTF-16LE" do
    let(:group_ids) { ["billing".encode("UTF-16LE")] }

    it { expect(result).not_to be_success }
    it { expect(utf8_result).not_to be_success }
  end

  context "when an id is not a String" do
    let(:group_ids) { ["billing", :orders] }

    it { expect(result).to be_success }
    it { expect(utf8_result).not_to be_success }
  end

  context "when the ids are not an array" do
    let(:group_ids) { "billing" }

    it { expect(result).not_to be_success }
    it { expect(utf8_result).not_to be_success }
  end

  context "when the ids are missing" do
    let(:result) { contract.call({}) }

    it { expect(result).not_to be_success }
    it { expect(contract.call({ utf8: true })).not_to be_success }
  end
end
