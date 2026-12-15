# frozen_string_literal: true

RSpec.describe_current do
  subject(:contract) { described_class.new }

  let(:result) { contract.call({ resource_name: "topic", principal: "User:*", host: "*" }) }

  context "when no field has a null byte" do
    it { expect(result).to be_success }
  end

  context "when the nullable fields are nil" do
    let(:result) { contract.call({ resource_name: nil, principal: nil, host: "*" }) }

    it { expect(result).to be_success }
  end

  context "when the resource name has a null byte" do
    let(:result) { contract.call({ resource_name: "topic\0x", principal: "User:*", host: "*" }) }

    it { expect(result).not_to be_success }
    it { expect(result.errors).to eq({ resource_name: "needs to be a name without a null byte" }) }
  end

  context "when the principal has a null byte" do
    let(:result) { contract.call({ resource_name: "topic", principal: "User:alice\0x", host: "*" }) }

    it { expect(result).not_to be_success }
    it { expect(result.errors).to eq({ principal: "needs to be a name without a null byte" }) }
  end

  context "when the host has a null byte" do
    let(:result) { contract.call({ resource_name: "topic", principal: "User:*", host: "*\0x" }) }

    it { expect(result).not_to be_success }
    it { expect(result.errors).to eq({ host: "needs to be a name without a null byte" }) }
  end
end
